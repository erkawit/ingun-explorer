import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'package_kind.dart';
import 'system.dart';

/// The place of the app among the others: in the menu of programs, as the one
/// that opens folders, and behind "Show in folder" of other programs.
class LinuxDesktop {
  static const file = '${Linux.id}.desktop';

  /// What starts this copy again.
  static String get program => PackageKind.program;

  // ---- the menu of programs

  static File get _own => File(p.join(Linux.dataHome, 'applications', file));

  /// Null where a package already put it there.
  static bool? get inMenu => PackageKind.current.packaged ? null : _own.existsSync() && _own.readAsStringSync().contains('\nExec=${quoted(program)} ');

  static Future<bool> setInMenu(bool on) async {
    final icon = File(p.join(Linux.dataHome, 'icons', 'hicolor', '512x512', 'apps', '${Linux.id}.png'));
    try {
      if (on) {
        await icon.parent.create(recursive: true);
        await icon.writeAsBytes((await rootBundle.load('assets/icon.png')).buffer.asUint8List());
        await _own.parent.create(recursive: true);
        await _own.writeAsString(entry(program));
      } else {
        for (final f in [_own, icon]) {
          if (f.existsSync()) await f.delete();
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('menu: $e');
      return false;
    }
    final update = Linux.which('update-desktop-database');
    if (update != null) await Process.run(update, ['-q', _own.parent.path]);
    return true;
  }

  static String entry(String program) => '''
[Desktop Entry]
Type=Application
Name=IngUn Explorer
GenericName=File Manager
GenericName[th]=ตัวจัดการไฟล์
Comment=Two panes, fast search, and transfers to servers and devices
Comment[th]=จัดการไฟล์แบบสองแผง ค้นหาเร็ว และโอนไฟล์ได้ทุกช่องทาง
Exec=${quoted(program)} %f
TryExec=${program.replaceAll(r'\', r'\\')}
Icon=${Linux.id}
Terminal=false
Categories=System;FileTools;FileManager;Utility;
Keywords=files;folders;explorer;ftp;smb;ไฟล์;โฟลเดอร์;
MimeType=inode/directory;
StartupNotify=true
StartupWMClass=${Linux.id}
''';

  /// Quotes for the Exec line of a desktop entry.
  static String quoted(String s) =>
      RegExp(r'^[\w@+./,:-]+$').hasMatch(s) ? s : '"${s.replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}').replaceAll(r'\', r'\\').replaceAll('%', '%%')}"';

  // ---- "Show in folder"

  static const _name = 'org.freedesktop.FileManager1';
  static File get _service => File(p.join(Linux.dataHome, 'dbus-1', 'services', '$_name.service'));
  static bool get answers => _service.existsSync();

  /// Has other programs' "Show in folder" start this app, or no longer.
  static Future<void> setAnswers(bool on) async {
    if (on) {
      await _service.parent.create(recursive: true);
      await _service.writeAsString(service(program, _usual()));
    } else if (_service.existsSync()) {
      await _service.delete();
    }
    try {
      await Linux.session.callMethod(
          destination: 'org.freedesktop.DBus', path: DBusObjectPath('/org/freedesktop/DBus'), interface: 'org.freedesktop.DBus', name: 'ReloadConfig');
      on ? await listen() : await Linux.session.releaseName(_name);
    } catch (e) {
      debugPrint('show in folder: $e');
    }
  }

  /// How the desktop's own file manager is started for this.
  static String? _usual() {
    for (final d in Linux.dataDirs.skip(1)) {
      final at = Directory(p.join(d, 'dbus-1', 'services'));
      if (!at.existsSync()) continue;
      for (final f in at.listSync().whereType<File>()) {
        try {
          final s = f.readAsStringSync();
          if (RegExp('^Name=${RegExp.escape(_name)}\\s*\$', multiLine: true).hasMatch(s)) return RegExp(r'^Exec=(.+)$', multiLine: true).firstMatch(s)?[1]?.trim();
        } on FileSystemException {
          // Not for us to read.
        }
      }
    }
    return null;
  }

  /// Gives way to [usual] when this app was removed without being asked.
  static String service(String program, String? usual) {
    // Read twice: by D-Bus, which knows quotes, and by the shell.
    String q(String s) => "'${s.replaceAll("'", r"'\''")}'";
    final script = 'if [ -x ${q(program)} ]; then exec ${q(program)} --show-items; fi${usual == null ? '' : '; exec $usual'}';
    return '[D-BUS Service]\nName=$_name\nExec=/bin/sh -c "${script.replaceAllMapped(RegExp(r'["\\$`]'), (m) => '\\${m[0]}')}"\n';
  }

  static _FileManager? _object;

  /// Folders that others asked for.
  static final asked = StreamController<List<String>>.broadcast();

  static Future<void> listen() async {
    if (!answers) return;
    try {
      if (_object == null) await Linux.session.registerObject(_object = _FileManager());
      await Linux.session.requestName(_name, flags: {DBusRequestNameFlag.replaceExisting, DBusRequestNameFlag.allowReplacement});
    } catch (e) {
      debugPrint('show in folder: $e');
    }
  }

  // ---- pictures of files

  /// A picture made by the desktop before, or by one of its programs now.
  static Future<Uint8List?> thumbnail(String path, int size, String type) async {
    final uri = Uri.file(path).toString(), name = '${md5.convert(utf8.encode(uri))}.png';
    final f = File(path);
    final int changed;
    try {
      changed = f.lastModifiedSync().millisecondsSinceEpoch ~/ 1000;
    } on FileSystemException {
      return null;
    }
    const sizes = [('normal', 128), ('large', 256), ('x-large', 512), ('xx-large', 1024)];
    for (final (dir, px) in sizes) {
      if (px < size && px < 512) continue;
      try {
        final b = await File(p.join(Linux.cacheHome, 'thumbnails', dir, name)).readAsBytes();
        if (madeAt(b) == changed) return b;
      } on FileSystemException {
        // None of that size.
      }
    }
    final out = File(p.join((await Directory.systemTemp.createTemp('ingun')).path, 'thumb.png'));
    try {
      for (final c in _thumbnailers(type)) {
        final args = [
          for (final a in split(c))
            a.replaceAllMapped(RegExp('%(.)'), (m) => switch (m[1]) { 'u' => uri, 'i' => path, 'o' => out.path, 's' => '$size', '%' => '%', _ => '' })
        ];
        if (await _run(args) && out.existsSync() && out.lengthSync() > 0) return await out.readAsBytes();
      }
      return null;
    } finally {
      await out.parent.delete(recursive: true);
    }
  }

  static Future<bool> _run(List<String> args) async {
    try {
      final z = await Process.start(args.first, args.sublist(1));
      unawaited(z.stdout.drain<void>());
      unawaited(z.stderr.drain<void>());
      return await z.exitCode.timeout(const Duration(seconds: 20), onTimeout: () {
            z.kill(ProcessSignal.sigkill);
            return 1;
          }) ==
          0;
    } on ProcessException {
      return false;
    }
  }

  static Iterable<String> _thumbnailers(String type) sync* {
    for (final d in Linux.dataDirs) {
      final at = Directory(p.join(d, 'thumbnailers'));
      if (!at.existsSync()) continue;
      for (final f in at.listSync().whereType<File>().where((f) => f.path.endsWith('.thumbnailer'))) {
        final s = f.readAsStringSync();
        final types = RegExp(r'^MimeType=(.*)$', multiLine: true).firstMatch(s)?[1] ?? '';
        final exec = RegExp(r'^Exec=(.*)$', multiLine: true).firstMatch(s)?[1];
        if (exec != null && types.split(';').any((t) => t.trim() == type)) yield exec;
      }
    }
    // Plasma has thumbnailers of its own kind, but usually one of these.
    if (type.startsWith('video/')) {
      yield 'ffmpegthumbnailer -i %i -o %o -s %s';
      yield 'ffmpeg -v quiet -ss 1 -i %i -frames:v 1 -vf scale=%s:-2 -y %o';
    }
  }

  /// The words of a command, as a desktop entry quotes them.
  static List<String> split(String s) => [
        for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"|(\S+)').allMatches(s)) m[1]?.replaceAllMapped(RegExp(r'\\(.)'), (x) => x[1]!) ?? m[2]!
      ];

  /// When the file was changed that a thumbnail shows: it says so inside.
  static int? madeAt(Uint8List png) {
    final d = ByteData.sublistView(png);
    for (var at = 8; at + 12 <= png.length;) {
      final n = d.getUint32(at), kind = String.fromCharCodes(png, at + 4, at + 8);
      if (kind == 'IDAT' || at + 12 + n > png.length) return null;
      if (kind == 'tEXt') {
        final t = latin1.decode(Uint8List.sublistView(png, at + 8, at + 8 + n));
        if (t.startsWith('Thumb::MTime\u0000')) return double.tryParse(t.substring(13))?.floor();
      }
      at += 12 + n;
    }
    return null;
  }

  // ---- other doors

  static Future<void> vpnSettings() async {
    for (final c in const [
      ['gnome-control-center', 'network'],
      ['systemsettings', 'kcm_networkmanagement'],
      ['systemsettings5', 'kcm_networkmanagement'],
      ['cinnamon-settings', 'network'],
      ['nm-connection-editor'],
    ]) {
      if (Linux.which(c.first) == null) continue;
      await Process.start(c.first, c.sublist(1), mode: ProcessStartMode.detached);
      return;
    }
  }

  static String deviceName() {
    try {
      final m = RegExp(r'^PRETTY_HOSTNAME="?([^"\n]+)', multiLine: true).firstMatch(File('/etc/machine-info').readAsStringSync());
      if (m != null) return m[1]!;
    } on FileSystemException {
      // Never named.
    }
    return Platform.localHostname;
  }
}

class _FileManager extends DBusObject {
  _FileManager() : super(DBusObjectPath('/org/freedesktop/FileManager1'));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != LinuxDesktop._name) return DBusMethodErrorResponse.unknownInterface();
    if (!const {'ShowFolders', 'ShowItems', 'ShowItemProperties'}.contains(call.name)) return DBusMethodErrorResponse.unknownMethod();
    if (call.signature != DBusSignature('ass')) return DBusMethodErrorResponse.invalidArgs();
    final paths = <String>{};
    for (final s in call.values.first.asStringArray()) {
      final u = Uri.tryParse(s);
      if (u == null || !u.isScheme('file')) continue;
      final path = Uri(scheme: 'file', path: u.path).toFilePath();
      paths.add(call.name == 'ShowFolders' ? path : p.dirname(path));
    }
    if (paths.isNotEmpty) LinuxDesktop.asked.add(paths.toList());
    return DBusMethodSuccessResponse();
  }
}
