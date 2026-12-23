import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../native.dart';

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
    // iOS names no single app; its share window has them all.
    if (Platform.isIOS) return await system(paths) ? Handed.chooser : Handed.missing;
    await Native.setClipboardFiles(paths, false);
    if (Platform.isMacOS) return await _call<bool>('openApp', {'app': app.name}) ?? false ? Handed.paste : Handed.missing;
    if (Platform.isWindows) return _windows(app, paths);
    return Handed.missing;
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
    final command = registryText('Software\\Classes\\$scheme\\shell\\open\\command');
    final linked = command == null ? null : RegExp(r'^\s*"([^"]+)"|^\s*(\S+)').firstMatch(command);
    final env = Platform.environment;
    for (final f in [
      linked?.group(1) ?? linked?.group(2),
      if (app == ShareApp.line) '${env['LOCALAPPDATA']}\\LINE\\bin\\LineLauncher.exe',
      if (app == ShareApp.telegram) '${env['APPDATA']}\\Telegram Desktop\\Telegram.exe',
    ]) {
      if (f != null && File(f).existsSync()) return f;
    }
    return null;
  }

  /// The default text of a key, for this person or else for the whole machine.
  static String? registryText(String key) {
    final get = DynamicLibrary.open('advapi32.dll').lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>)>('RegGetValueW');
    const chars = 2048, text = 0x2;
    final k = key.toNativeUtf16(), out = calloc<Uint16>(chars), size = calloc<Uint32>();
    try {
      // HKEY_CURRENT_USER and HKEY_LOCAL_MACHINE.
      for (final root in [0x80000001, 0x80000002]) {
        size.value = chars * 2;
        if (get(root.toSigned(32), k, nullptr, text, nullptr, out.cast(), size) == 0) return out.cast<Utf16>().toDartString();
      }
      return null;
    } finally {
      malloc.free(k);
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
      Platform.isWindows ? system(paths) : await _call<bool>('mailTo', {'paths': paths, 'to': to, 'subject': subject, 'text': text}) ?? false;

  static Future<void> openUrl(String url) async {
    if (Platform.isWindows || Platform.isLinux) {
      await Native.openFile(url);
    } else {
      await _call<bool>('openUrl', {'url': url});
    }
  }
}
