import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../linux/system.dart';
import '../native.dart';
import '../vfs.dart';

enum ShareApp { line, telegram }

enum Handed {
  /// The app is open and asks where the files should go.
  chooser,

  /// The app is open and the files are on the clipboard, to be pasted there.
  paste,

  /// It takes one file at a time.
  single,
  missing,
}

/// What IngUn Compress, the app beside this one, is asked to do with files.
enum CompressTask { compress, extract, open }

enum CompressAnswer {
  ok,
  missing,

  /// More names than one command can hold.
  tooMany,
}

/// Archives IngUn Compress can open.
final _compressOpens = RegExp(r'\.(ingun|zip|7z|rar|tar|gz|tgz|bz2|tbz2|xz|txz|zst)$', caseSensitive: false);

/// What IngUn Compress can do with [items] on this device, in the order shown.
List<CompressTask> compressTasks(List<Entry> items, {bool? windows, bool? android}) {
  // Its Android version takes files only, and other apps cannot hand it folders.
  if (items.isEmpty || (android ?? Platform.isAndroid) && items.any((e) => e.isDir)) return const [];
  final archive = items.length == 1 && !items.first.isDir && _compressOpens.hasMatch(items.first.name);
  return [
    // It unpacks a single archive it is given. Only on Windows can it be told to pack that once more.
    if (!archive || (windows ?? Platform.isWindows)) CompressTask.compress,
    if (archive) CompressTask.extract,
    CompressTask.open,
  ];
}

/// Passes files to other apps, which send them with the person's own account.
class Handoff {
  static const _ch = MethodChannel('ingun/native');

  static Future<T?> _call<T>(String m, Map<String, Object?> a) async {
    try {
      return await _ch.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    }
  }

  static Future<Handed> to(ShareApp app, List<String> paths) async {
    if (Platform.isAndroid) {
      return switch (await _call<String>('shareTo', {'app': app.name, 'paths': paths})) {
        'ok' => Handed.chooser,
        'single' => Handed.single,
        _ => Handed.missing,
      };
    }
    await Native.setClipboardFiles(paths, false);
    if (Platform.isMacOS) return await _call<bool>('openApp', {'app': app.name}) ?? false ? Handed.paste : Handed.missing;
    if (Platform.isWindows) return _windows(app, paths);
    if (Linux.on) return _linux(app, paths);
    return Handed.missing;
  }

  /// Opens IngUn Compress with files and folders of this device.
  static Future<CompressAnswer> compress(CompressTask task, List<String> paths) async {
    var ok = false;
    if (Platform.isAndroid) {
      ok = await _call<String>('shareTo', {'app': 'compress', 'paths': paths}) == 'ok';
    } else if (Platform.isMacOS) {
      ok = await _call<bool>('openApp', {'app': 'compress', 'paths': paths}) ?? false;
    } else if (Platform.isWindows) {
      final exe = _programBehind(r'Software\Classes\IngUnCompress.File\shell\open\command');
      if (exe == null || !File(exe).existsSync()) return CompressAnswer.missing;
      final args = [if (task == CompressTask.compress) '--compress', ...paths];
      // Windows allows 32,767 characters, quotes and spaces included.
      if (args.fold(exe.length + 3, (n, a) => n + a.length + 3) > 32000) return CompressAnswer.tooMany;
      try {
        await Process.start(exe, args, mode: ProcessStartMode.detached, workingDirectory: p.dirname(exe));
        ok = true;
      } on ProcessException {
        // Removed without its uninstaller, for example.
      }
    }
    if (Linux.on) {
      final exe = Linux.which('ingun-compress');
      if (exe == null) return CompressAnswer.missing;
      await Process.start(exe, [if (task == CompressTask.compress) '--compress', ...paths], mode: ProcessStartMode.detached);
      ok = true;
    }
    return ok ? CompressAnswer.ok : CompressAnswer.missing;
  }

  /// Telegram as a package, from Flathub or from the Snap Store.
  static Future<Handed> _linux(ShareApp app, List<String> paths) async {
    if (app != ShareApp.telegram) return Handed.missing;
    final direct = paths.length == 1 ? ['-sendpath', paths.first] : const <String>[];
    for (final name in ['telegram-desktop', 'Telegram', 'telegram', 'org.telegram.desktop']) {
      final exe = Linux.which(name) ?? (name.contains('.') ? _flatpak(name) : null);
      if (exe == null) continue;
      await Process.start(exe, direct, mode: ProcessStartMode.detached);
      return direct.isEmpty ? Handed.paste : Handed.chooser;
    }
    return Handed.missing;
  }

  static String? _flatpak(String id) =>
      [p.join(Linux.dataHome, 'flatpak'), '/var/lib/flatpak'].map((d) => p.join(d, 'exports', 'bin', id)).where((f) => File(f).existsSync()).firstOrNull;

  /// Whether IngUn Text Editor is asked through the system half. Windows and
  /// Linux need none for it; tests that stand in for that half say yes.
  static bool editorByChannel = !Platform.isWindows && !Linux.on;

  /// Its installer puts it in the right-click menu of every file (Windows), its
  /// packages among the system's commands (Linux).
  static String? _editorProgram() {
    if (Linux.on) return Linux.which('ingun-text-editor');
    final exe = _programBehind(r'Software\Classes\*\shell\IngUnTextEditor\command');
    return exe != null && File(exe).existsSync() ? exe : null;
  }

  static Future<bool> hasEditor() async => editorByChannel
      ? await _call<bool>('hasApp', {'app': 'editor'}) ?? false
      : _editorProgram() != null || Linux.on && await Native.appFor('', _editorEntry) != null;

  /// How the menu of a Linux desktop knows it, such as an AppImage put there.
  static const _editorEntry = 'ingun-text-editor.desktop';

  /// Opens a file of this device in IngUn Text Editor; false if that is not installed.
  static Future<bool> edit(String path) async {
    if (editorByChannel) {
      try {
        return await _call<bool>('editFile', {'path': path}) ?? false;
      } on PlatformException catch (e) {
        debugPrint('editor: ${e.message}');
        return false;
      }
    }
    final exe = _editorProgram();
    if (exe == null) return Linux.on && await Native.openIn(path, _editorEntry);
    try {
      await Process.start(exe, [path], mode: ProcessStartMode.detached, workingDirectory: Linux.on ? null : p.dirname(exe));
      return true;
    } on ProcessException {
      return false;
    }
  }

  static Future<Handed> _windows(ShareApp app, List<String> paths) async {
    final exe = windowsApp(app);
    if (exe == null) return Handed.missing;
    try {
      // The switch behind Telegram's own entry in the "Send to" menu.
      final direct = app == ShareApp.telegram && paths.length == 1;
      await Process.start(exe, direct ? ['-sendpath', paths.first] : const [], mode: ProcessStartMode.detached, workingDirectory: p.dirname(exe));
      return direct ? Handed.chooser : Handed.paste;
    } on ProcessException {
      return Handed.missing;
    }
  }

  /// Where the app is installed: the program behind its links, or its usual place.
  static String? windowsApp(ShareApp app) {
    final scheme = app == ShareApp.line ? 'line' : 'tg';
    final env = Platform.environment;
    for (final f in [
      _programBehind('Software\\Classes\\$scheme\\shell\\open\\command'),
      if (app == ShareApp.line) '${env['LOCALAPPDATA']}\\LINE\\bin\\LineLauncher.exe',
      if (app == ShareApp.telegram) '${env['APPDATA']}\\Telegram Desktop\\Telegram.exe',
    ]) {
      if (f != null && File(f).existsSync()) return f;
    }
    return null;
  }

  /// The program that the command in this key starts.
  static String? _programBehind(String key) {
    final command = registryText(key);
    final m = command == null ? null : RegExp(r'^\s*"([^"]+)"|^\s*(\S+)').firstMatch(command);
    return m?.group(1) ?? m?.group(2);
  }

  /// The default text of a key or its [value], for this person or else for the
  /// whole machine.
  static String? registryText(String key, [String? value]) {
    final get = DynamicLibrary.open('advapi32.dll').lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>)>('RegGetValueW');
    const chars = 2048, text = 0x2;
    final k = key.toNativeUtf16(), v = value?.toNativeUtf16() ?? nullptr, out = calloc<Uint16>(chars), size = calloc<Uint32>();
    try {
      // HKEY_CURRENT_USER and HKEY_LOCAL_MACHINE.
      for (final root in [0x80000001, 0x80000002]) {
        size.value = chars * 2;
        if (get(root.toSigned(32), k, v, text, nullptr, out.cast(), size) == 0) return out.cast<Utf16>().toDartString();
      }
      return null;
    } finally {
      malloc.free(k);
      if (v != nullptr) malloc.free(v);
      calloc.free(out);
      calloc.free(size);
    }
  }

  /// The system's own share window, with every app that takes files.
  static Future<bool> system(List<String> paths) async =>
      await _call<bool>('shareSheet', {'paths': paths, 'title': paths.length == 1 ? p.basename(paths.first) : 'IngUn Explorer (${paths.length})'}) ?? false;

  /// Whether [mailApp] fills in the address and text on this system.
  static bool get mailTakesText => !Platform.isWindows;

  /// Opens a new message, with the files attached, in the mail app that is already signed in.
  static Future<bool> mailApp(List<String> paths, {List<String> to = const [], String subject = '', String text = ''}) async =>
      // New Outlook has no other door for files than the share window.
      Linux.on ? _linuxMail(paths, to, subject, text) : Platform.isWindows ? system(paths) : await _call<bool>('mailTo', {'paths': paths, 'to': to, 'subject': subject, 'text': text}) ?? false;

  static Future<bool> _linuxMail(List<String> paths, List<String> to, String subject, String text) async {
    if (Linux.which('xdg-email') == null) return false;
    final r = await Process.run('xdg-email', [
      '--utf8', if (subject.isNotEmpty) ...['--subject', subject], if (text.isNotEmpty) ...['--body', text], //
      for (final f in paths) ...['--attach', f],
      ...to,
    ]);
    return r.exitCode == 0;
  }

  static Future<void> openUrl(String url) async {
    if (Platform.isWindows || Platform.isLinux) {
      await Native.openFile(url);
    } else {
      await _call<bool>('openUrl', {'url': url});
    }
  }
}
