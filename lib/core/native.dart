import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'apps.dart';
import 'linux/burn.dart';
import 'linux/desktop.dart';
import 'linux/drives.dart';
import 'linux/package_kind.dart';
import 'linux/secrets.dart';
import 'linux/system.dart';

class Volume {
  Volume(this.path, this.label, this.free, this.total, {this.removable = false, this.network = false, this.disk = '', this.remote = ''});
  final String path, label;
  final int free, total;

  /// Can be unplugged: USB sticks and disks, memory cards, discs, disk images.
  final bool removable;

  /// A server's folder that the system shows as a drive.
  final bool network;

  /// The same for all volumes on one disk, which leave together; empty = unknown.
  final String disk;

  /// Address of a network drive, such as \\\\nas\\photos.
  final String remote;
}

enum EjectState {
  ok,

  /// Something still uses the drive.
  busy,

  /// Files are being copied from or to it, by this app.
  copying,

  /// The system's own page was opened to do it there (Android).
  system,
  failed,
}

class EjectResult {
  const EjectResult(this.state, {this.by = '', this.why = ''});
  final EjectState state;

  /// The program that uses the drive, where the system tells.
  final String by;

  /// What the system says went wrong.
  final String why;
}

class DropEvent {
  DropEvent(this.kind, this.pos, this.paths, this.token, this.move);

  /// over, leave or drop
  final String kind;
  final Offset pos;
  final List<String> paths;

  /// Android: content from another app, waiting to be saved with [Native.saveDrop].
  final int? token;
  final bool? move;
}

/// Doorway to the parts only the operating system can do. The other half is
/// windows/runner/native.cpp, macos/Runner/Native.swift and
/// android/.../MainActivity.kt. On Linux it is lib/core/linux, and
/// linux/runner/native.cc for what needs GTK.
class Native {
  static const _ch = MethodChannel('ingun/native');
  static final _drops = StreamController<DropEvent>.broadcast();
  static Stream<DropEvent> get drops => _drops.stream;

  /// Folders another program asked for; ones that come early wait for the window.
  static final openRequests = StreamController<String>();

  /// What the program that is choosing files answers, see lib/pick.
  static final pickAnswers = StreamController<String>.broadcast();

  /// A drive was plugged in, unplugged, connected or disconnected.
  static final _volumesChanged = StreamController<void>.broadcast();
  static Stream<void> get volumesChanged => _volumesChanged.stream;

  /// How far a disc or image is, see burn.dart.
  static final _burnProgress = StreamController<Map<dynamic, dynamic>>.broadcast();
  static Stream<Map<dynamic, dynamic>> get burnProgress => _burnProgress.stream;

  /// Whether this system has such a half. Tests that stand in for it say yes.
  static bool supported = Platform.isWindows || Platform.isAndroid || Platform.isMacOS || Linux.on;

  static void init() {
    if (!supported) return;
    if (Linux.on) {
      LinuxDrives.watch(() => _volumesChanged.add(null));
      LinuxDesktop.asked.stream.listen((paths) {
        paths.forEach(openRequests.add);
        unawaited(_call('present'));
      });
    }
    _ch.setMethodCallHandler((c) async {
      final a = (c.arguments as Map?) ?? {};
      if (c.method == 'openPath') {
        openRequests.add(a['path'] as String);
        return;
      }
      if (c.method == 'pickAnswer') {
        pickAnswers.add(a['line'] as String);
        return;
      }
      if (c.method == 'burnProgress') {
        _burnProgress.add(a);
        return;
      }
      if (c.method == 'volumesChanged') {
        _volumesChanged.add(null);
        return;
      }
      _drops.add(DropEvent(
          c.method.replaceFirst('drag', '').toLowerCase(),
          Offset((a['x'] as num? ?? 0).toDouble(), (a['y'] as num? ?? 0).toDouble()),
          (a['paths'] as List?)?.cast<String>() ?? const [],
          a['token'] as int?,
          a['move'] as bool?));
    });
  }

  static Future<T?> _call<T>(String m, [Map<String, Object?>? a]) async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('native $m: ${e.message}');
      return null;
    }
  }

  static Future<bool> hasStorageAccess() async => !Platform.isAndroid || (await _call<bool>('hasStorage') ?? false);
  static Future<void> requestStorageAccess() => _call('requestStorage');

  static Future<List<Volume>> volumes() async {
    if (Platform.isWindows) {
      final about = _call<List<dynamic>>('drives');
      final drives = await compute((_) => _windowsDrives(), null);
      final by = {for (final m in (await about ?? []).cast<Map<dynamic, dynamic>>()) m['path'] as String: m};
      return [
        for (final v in drives)
          if (by[v.path]?['empty'] != true)
            Volume(v.path, v.label, v.free, v.total,
                removable: by[v.path]?['external'] as bool? ?? v.removable,
                network: v.network,
                disk: switch (by[v.path]?['disk']) { final int n when n >= 0 => '$n', _ => '' },
                remote: by[v.path]?['remote'] as String? ?? '')
      ];
    }
    if (Platform.isAndroid || Platform.isMacOS) {
      return [
        for (final v in (await _call<List<dynamic>>('volumes') ?? []).cast<Map<dynamic, dynamic>>())
          Volume(v['path'] as String, v['label'] as String, v['free'] as int, v['total'] as int,
              removable: v['removable'] as bool,
              network: v['network'] as bool? ?? false,
              disk: v['disk'] as String? ?? '',
              remote: v['remote'] as String? ?? '')
      ];
    }
    return Linux.on ? LinuxDrives.volumes() : [Volume('/', 'System', 0, 0)];
  }

  /// Unplugs a drive safely, with everything else on the same disk, or
  /// disconnects a network drive. [force] cuts off files that are open on a
  /// network drive (Windows).
  static Future<EjectResult> eject(Volume v, {bool force = false}) async {
    if (Linux.on) return LinuxDrives.eject(v);
    final m = await _call<Map<dynamic, dynamic>>(v.network && Platform.isWindows ? 'disconnect' : 'eject', {'path': v.path, 'force': force});
    if (m == null) return const EjectResult(EjectState.failed);
    return EjectResult(EjectState.values.byName(m['state'] as String), by: m['by'] as String? ?? '', why: m['why'] as String? ?? '');
  }

  static Future<List<Map<dynamic, dynamic>>> list(String method) async => Linux.on
      ? await (method == 'burners' ? LinuxBurn.burners() : LinuxBurn.targets())
      : (await _call<List<dynamic>>(method) ?? []).cast<Map<dynamic, dynamic>>();
  static Future<Map<dynamic, dynamic>?> burn(String method, Map<String, Object?> args) =>
      Linux.on ? _linuxBurn(method, args) : _call<Map<dynamic, dynamic>>(method, args);
  static Future<Map<dynamic, dynamic>?> _linuxBurn(String method, Map<String, Object?> a) async {
    void report(String phase, double part) => _burnProgress.add({'phase': phase, 'part': part});
    final path = a['path'] as String? ?? '', id = a['id'] as String? ?? '';
    final erase = a['erase'] == true, check = a['check'] == true;
    switch (method) {
      case 'burnCancel':
        LinuxBurn.cancel();
        return null;
      case 'burnFiles':
        return LinuxBurn.answer(await LinuxBurn.burnFiles((a['paths']! as List).cast<String>(), a['name']! as String, id, erase: erase, check: check, report: report));
      case 'burnImage':
        return LinuxBurn.answer(await LinuxBurn.burnImage(path, id, erase: erase, check: check, report: report));
      default:
        return LinuxBurn.answer(await LinuxBurn.writeImage(path, a['layout'] as String? ?? '', a['device']! as String, id, check: check, report: report));
    }
  }

  static Future<int?> burnSize(String device, String id) => _call<int>('burnSize', {'device': device, 'id': id});
  static Future<bool> burnAllow(String device) async => await _call<bool>('burnAllow', {'device': device}) ?? false;

  static Future<bool> openFile(String path) async {
    if (Platform.isWindows) return _shellOpen(path);
    if (Platform.isAndroid || Platform.isMacOS || Linux.on) return await _call<bool>('open', {'path': path}) ?? false;
    await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
    return true;
  }

  /// The program that opens files like [path]: the one called [id], or the
  /// system's own choice. Null if it is gone or the system has none.
  static Future<AppInfo?> appFor(String path, [String id = '']) async {
    final m = await _call<Map<dynamic, dynamic>>('appFor', {'path': path, 'app': id});
    return m == null ? null : AppInfo.of(m);
  }

  /// Programs that can open files like [path], the system's choice first. On
  /// Android [all] adds the ones that did not ask for this kind of file.
  static Future<List<AppInfo>> appsFor(String path, {bool all = false}) async => [
        for (final m in await _call<List<dynamic>>('appsFor', {'path': path, 'all': all}) ?? const []) AppInfo.of(m as Map<dynamic, dynamic>)
      ];

  /// Where the 7-Zip is that came with the app (Android and Linux).
  static Future<String?> sevenZip() async => Linux.on ? PackageKind.sevenZip : (Platform.isAndroid ? await _call<String>('sevenZip') : null);

  /// Names from an old archive as text, read in the code page usual for [language].
  static Future<List<String>?> decodeNames(List<List<int>> names, String language) async =>
      (await _call<List<dynamic>>('decodeNames', {'names': [for (final n in names) Uint8List.fromList(n)], 'language': language}))?.cast<String>();

  static Future<bool> openIn(String path, String id) async => await _call<bool>('openIn', {'path': path, 'app': id}) ?? false;

  /// Asks for a program that is not in the list (not on Android).
  static Future<AppInfo?> pickApp() async {
    final m = await _call<Map<dynamic, dynamic>>('pickApp');
    return m == null ? null : AppInfo.of(m);
  }

  /// Whether a Mac started the app from its disk image, where it installs itself.
  static Future<bool> isSetup() async => await _call<bool>('isSetup') ?? false;

  /// Turns the window into the installer's: fixed size, centered, no frame.
  static Future<void> setupWindow(Size s) => _call('setupWindow', {'width': s.width, 'height': s.height});
  static Future<void> dragWindow() => _call('dragWindow');
  static Future<void> minimizeWindow() => _call('minimizeWindow');
  static Future<String?> pickFolder(String start) => _call<String>('pickFolder', {'path': start});

  static Future<void> secondWindow() async {
    if (Platform.isWindows) {
      await Process.start(Platform.resolvedExecutable, [], mode: ProcessStartMode.detached);
    } else if (Linux.on) {
      await Process.start(LinuxDesktop.program, [], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      // …/IngUn Explorer.app/Contents/MacOS/IngUn Explorer
      await Process.start('open', ['-n', p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)))]);
    } else {
      await _call('secondWindow');
    }
  }

  /// Whether folders open in this app instead of the system's file manager;
  /// null where that can't be chosen, such as in a portable copy.
  static Future<bool?> isDefault() async => Linux.on ? await _call<String>('folderApp') == LinuxDesktop.file : await _call<bool>('isDefault');
  static Future<bool> setDefault(bool on) async => Linux.on ? _linuxDefault(on) : await _call<bool>('setDefault', {'on': on}) ?? false;

  /// Remembers which program it was before, to give folders back to it.
  static Future<bool> _linuxDefault(bool on) async {
    final before = File(p.join(Linux.dataHome, Linux.id, 'folders-before'));
    try {
      if (on) {
        // The system knows programs by their entry in the menu.
        if (LinuxDesktop.inMenu == false && !await LinuxDesktop.setInMenu(true)) return false;
        final now = await _call<String>('folderApp') ?? '';
        if (now != LinuxDesktop.file) {
          await before.parent.create(recursive: true);
          await before.writeAsString(now);
        }
        if (!(await _call<bool>('setFolderApp', {'app': LinuxDesktop.file}) ?? false)) return false;
      } else {
        final to = before.existsSync() ? await before.readAsString() : '';
        if (!(await _call<bool>('setFolderApp', {'app': to}) ?? false)) return false;
        if (before.existsSync()) await before.delete();
      }
      await LinuxDesktop.setAnswers(on);
      return true;
    } on FileSystemException catch (e) {
      debugPrint('default: $e');
      return false;
    }
  }

  /// The same for the window in which other programs choose files (Windows).
  static Future<bool?> isDialog() => _call<bool>('isDialog');
  static Future<bool> setDialog(bool on) async => await _call<bool>('setDialog', {'on': on}) ?? false;

  /// What another program wants chosen, and the way back to it.
  static Future<String> pickRequest() async => await _call<String>('pickRequest') ?? '';
  static Future<void> pickSend(String text) => _call('pickSend', {'text': text});
  static Future<void> pickClose() => _call('pickClose');
  static Future<void> windowTitle(String text) => _call('windowTitle', {'text': text});
  static Future<bool> fileTypeKnown(String ending) async => await _call<bool>('fileTypeKnown', {'text': ending}) ?? false;

  static Future<void> vpnSettings() async {
    if (Platform.isWindows) {
      _shellOpen('ms-settings:network-vpn');
    } else if (Linux.on) {
      await LinuxDesktop.vpnSettings();
    } else {
      await _call('vpnSettings');
    }
  }

  static Future<void> openRecycleBin() async {
    if (Platform.isMacOS) {
      await _call('openTrash');
    } else {
      _shellOpen('shell:RecycleBinFolder');
    }
  }

  /// Mac: moves files to the Trash and tells where each one went.
  static Future<List<String>> macTrash(List<String> paths) async =>
      ((await _ch.invokeMethod<List<dynamic>>('trash', {'paths': paths})) ?? []).cast<String>();


  /// Picture of a file (video frame, PDF page, whatever the system can draw).
  static Future<Uint8List?> thumbnail(String path, int size) async => Linux.on
      ? LinuxDesktop.thumbnail(path, size, await _call<String>('typeOf', {'path': path}) ?? '')
      : await _call<Uint8List>('thumb', {'path': path, 'size': size});

  /// The size of each page of a PDF in points; null if it cannot be read.
  static Future<List<Size>?> pdfPages(String path) async {
    final l = Platform.isLinux ? await _linuxPdf(path) : await _call<List<dynamic>>('pdfPages', {'path': path});
    if (l == null || l.length < 2) return null;
    return [for (var i = 0; i + 1 < l.length; i += 2) Size((l[i] as num).toDouble(), (l[i + 1] as num).toDouble())];
  }

  /// A page as a picture, [width] pixels wide.
  static Future<Uint8List?> pdfPage(String path, int index, int width) async {
    if (Platform.isLinux) {
      final r = await Process.run('pdftoppm', ['-png', '-f', '${index + 1}', '-l', '${index + 1}', '-scale-to-x', '$width', '-scale-to-y', '-1', path], stdoutEncoding: null);
      return r.exitCode == 0 ? Uint8List.fromList(r.stdout as List<int>) : null;
    }
    return _call<Uint8List>('pdfPage', {'path': path, 'page': index, 'width': width});
  }

  /// Linux reads PDFs with the tools of Poppler. Our packages ask for them, and
  /// desktops bring them along for printing.
  static Future<List<num>?> _linuxPdf(String path) async {
    final ProcessResult r;
    try {
      r = await Process.run('pdfinfo', ['-l', '9999', path], environment: {'LC_ALL': 'C'});
    } on ProcessException {
      return null;
    }
    final sizes = RegExp(r'^Page\s+\d+ size:\s+([\d.]+) x ([\d.]+)', multiLine: true).allMatches('${r.stdout}');
    return [for (final m in sizes) ...[num.parse(m[1]!), num.parse(m[2]!)]];
  }

  /// Hands files to the system so they can be dropped into other apps.
  static Future<void> startDrag(List<String> paths) => _call('startDrag', {'paths': paths});
  static Future<bool> inSplitScreen() async => await _call<bool>('inMultiWindow') ?? false;

  /// Saves what another app dropped; returns the new paths.
  static Future<List<String>> saveDrop(int token, String dir) async =>
      (await _call<List<dynamic>>('saveDrop', {'token': token, 'dir': dir}) ?? []).cast<String>();

  static Future<List<String>> clipboardFiles() async =>
      Platform.isWindows || Platform.isMacOS || Linux.on ? (await _call<List<dynamic>>('getClipboard') ?? []).cast<String>() : const [];
  static Future<void> setClipboardFiles(List<String> paths, bool cut) async {
    if (Platform.isWindows || Platform.isMacOS || Linux.on) await _call('setClipboard', {'paths': paths, 'cut': cut});
  }

  static Future<void> titleBar(bool dark) async {
    if (Platform.isWindows || Platform.isMacOS || Linux.on) await _call('titleBar', {'dark': dark});
  }

  /// Keeps Android from suspending the app during transfers.
  static Future<void> transferNotice(String? text, [int percent = 0]) async {
    if (Platform.isAndroid) await _call('service', {'text': text, 'percent': percent});
  }

  static Future<String> deviceName() async =>
      Linux.on ? LinuxDesktop.deviceName() : await _call<String>('deviceName') ?? Platform.localHostname;

  static final _secrets = LinuxSecrets();

  /// Encrypts with a key tied to this user account (Windows DPAPI, Mac
  /// Keychain, Linux keyring) or this phone (Android Keystore).
  static Future<String> protect(String s) async {
    if (s.isEmpty) return '';
    final b = Linux.on ? await _secrets.seal(utf8.encode(s)) : await _call<Uint8List>('protect', {'data': utf8.encode(s)});
    // Without system protection the password is not kept at all.
    return b == null ? '' : base64.encode(b);
  }

  static Future<String> unprotect(String s) async {
    if (s.isEmpty) return '';
    final b = Linux.on ? await _secrets.open(base64.decode(s)) : await _call<Uint8List>('unprotect', {'data': base64.decode(s)});
    return b == null ? '' : utf8.decode(b);
  }

  static Map<String, String> knownFolders() {
    final out = <String, String>{};
    void add(String k, String path) {
      if (Directory(path).existsSync()) out[k] = path;
    }

    if (Platform.isWindows) {
      const ids = {
        'home': '{5E6C858F-0E22-4760-9AFE-EA3317B67173}',
        'desktop': '{B4BFCC3A-DB2C-424C-B029-7FE99A87C641}',
        'documents': '{FDD39AD0-238F-46AF-ADB4-6C85480369C7}',
        'downloads': '{374DE290-123F-4565-9164-39C4925E467B}',
        'pictures': '{33E28130-4E1E-4676-835A-98395C3BC3BB}',
        'music': '{4BD8D571-6D19-48D3-BE97-422220080E43}',
        'videos': '{18989B1D-99B5-455B-841C-AB7C74E4DDFC}',
      };
      for (final e in ids.entries) {
        final path = _knownFolder(e.value);
        if (path != null) add(e.key, path);
      }
    } else if (Linux.on) {
      Linux.folders().forEach(add);
    } else if (Platform.isLinux || Platform.isMacOS) {
      final h = Platform.environment['HOME'] ?? '/';
      add('home', h);
      for (final (k, n) in [('desktop', 'Desktop'), ('documents', 'Documents'), ('downloads', 'Downloads'), ('pictures', 'Pictures'), if (Platform.isMacOS) ...[('music', 'Music'), ('videos', 'Movies'), ('applications', '/Applications')]]) {
        add(k, p.join(h, n));
      }
    }
    return out;
  }

  static String? _knownFolder(String guid) {
    final id = calloc<Uint8>(16), out = calloc<Pointer<Utf16>>();
    final text = guid.toNativeUtf16();
    try {
      final ole = DynamicLibrary.open('ole32.dll'), sh = DynamicLibrary.open('shell32.dll');
      ole.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint8>), int Function(Pointer<Utf16>, Pointer<Uint8>)>('CLSIDFromString')(text, id);
      final hr = sh.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32, IntPtr, Pointer<Pointer<Utf16>>),
          int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Utf16>>)>('SHGetKnownFolderPath')(id, 0, 0, out);
      if (hr != 0) return null;
      final s = out.value.toDartString();
      ole.lookupFunction<Void Function(Pointer<Utf16>), void Function(Pointer<Utf16>)>('CoTaskMemFree')(out.value);
      return s;
    } finally {
      calloc.free(id);
      calloc.free(out);
      malloc.free(text);
    }
  }

  static List<Volume> _windowsDrives() {
    final k = DynamicLibrary.open('kernel32.dll');
    final mask = k.lookupFunction<Uint32 Function(), int Function()>('GetLogicalDrives')();
    final type = k.lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetDriveTypeW');
    final info = k.lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32),
        int Function(Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int)>('GetVolumeInformationW');
    final space = k.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
    final out = <Volume>[];
    for (var i = 0; i < 26; i++) {
      if (mask & (1 << i) == 0) continue;
      final root = '${String.fromCharCode(65 + i)}:\\';
      final r = root.toNativeUtf16(), label = calloc<Uint16>(262).cast<Utf16>();
      final nums = calloc<Uint64>(3);
      final t = type(r);
      // Asking a sleeping network drive for its size can block for a minute.
      var name = '', free = 0, total = 0;
      if (t != 4) {
        if (info(r, label, 261, nullptr, nullptr, nullptr, nullptr, 0) != 0) name = label.toDartString();
        if (space(r, nums, nums + 1, nums + 2) != 0) {
          free = nums[0];
          total = nums[1];
        }
      }
      malloc.free(r);
      calloc.free(label);
      calloc.free(nums);
      if (t == 5 && total == 0) continue;
      final d = root.substring(0, 2);
      out.add(Volume(root, name.isEmpty ? d : '$name ($d)', free, total, removable: t == 2, network: t == 4));
    }
    return out;
  }

  static bool _shellOpen(String what) {
    final f = DynamicLibrary.open('shell32.dll').lookupFunction<
        IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)>('ShellExecuteW');
    final w = what.toNativeUtf16();
    final dir = (what.contains(r'\') ? p.dirname(what) : '').toNativeUtf16();
    try {
      return f(0, nullptr, w, nullptr, dir, 1) > 32;
    } finally {
      malloc.free(w);
      malloc.free(dir);
    }
  }
}
