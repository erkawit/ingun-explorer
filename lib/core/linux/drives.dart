import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../native.dart';
import 'system.dart';

typedef Facts = Map<String, Map<String, DBusValue>>;

/// A disk, partition or image file, as UDisks knows it.
class Block {
  Block(this.path, Facts facts, this.drive)
      : _b = facts['$_ud.Block'] ?? const {},
        loop = facts.containsKey('$_ud.Loop'),
        table = facts.containsKey('$_ud.PartitionTable'),
        partition = facts.containsKey('$_ud.Partition'),
        mounts = [for (final m in facts['$_ud.Filesystem']?['MountPoints']?.asArray() ?? const <DBusValue>[]) bytesText(m)],
        encrypted = facts.containsKey('$_ud.Encrypted');
  static const _ud = 'org.freedesktop.UDisks2';
  final DBusObjectPath path;
  final Map<String, DBusValue> _b;
  final bool loop, table, partition, encrypted;
  final List<String> mounts;

  /// Its drive, which has all partitions in common; '/' for none.
  final DBusObjectPath drive;

  String get device => bytesText(_b['Device']);
  String get label => _b['IdLabel']?.asString() ?? '';
  int get size => _b['Size']?.asUint64() ?? 0;
  bool get readOnly => _b['ReadOnly']?.asBoolean() ?? false;

  /// Part of the computer, as far as UDisks can tell.
  bool get system => _b['HintSystem']?.asBoolean() ?? true;
  bool get ignored => _b['HintIgnore']?.asBoolean() ?? false;
}

/// A path in UDisks is a row of bytes with a zero at the end.
String bytesText(DBusValue? v) => v == null ? '' : systemEncodingDecode([for (final b in v.asByteArray()) if (b != 0) b]);
String systemEncodingDecode(List<int> b) => const SystemEncoding().decode(b);

/// The drives of this computer, over UDisks, which every desktop has.
class UDisks {
  UDisks(this.blocks, this._drives);
  static const name = 'org.freedesktop.UDisks2';
  final List<Block> blocks;
  final Map<String, Map<String, DBusValue>> _drives;

  /// Null where the service is missing.
  static Future<UDisks?> look() async {
    try {
      final r = await Linux.system.callMethod(
          destination: name,
          path: DBusObjectPath('/org/freedesktop/UDisks2'),
          interface: 'org.freedesktop.DBus.ObjectManager',
          name: 'GetManagedObjects').timeout(const Duration(seconds: 8));
      final all = <DBusObjectPath, Facts>{
        for (final MapEntry(:key, :value) in r.returnValues.first.asDict().entries)
          key.asObjectPath(): {for (final i in value.asDict().entries) i.key.asString(): i.value.asStringVariantDict()}
      };
      DBusObjectPath driveOf(DBusObjectPath at) {
        final b = all[at]?['$name.Block'];
        final inside = b?['CryptoBackingDevice']?.asObjectPath();
        if (inside != null && inside.value != '/') return driveOf(inside);
        return b?['Drive']?.asObjectPath() ?? DBusObjectPath('/');
      }

      return UDisks([
        for (final e in all.entries)
          if (e.value.containsKey('$name.Block')) Block(e.key, e.value, driveOf(e.key))
      ], {
        for (final e in all.entries) e.key.value: ?e.value['$name.Drive']
      });
    } catch (e) {
      debugPrint('udisks: $e');
      return null;
    }
  }

  Map<String, DBusValue> drive(Block b) => _drives[b.drive.value] ?? const {};
  Map<String, Map<String, DBusValue>> get drives => _drives;

  Block? mountedAt(String path) => blocks.where((b) => b.mounts.contains(path)).firstOrNull;

  /// All that leaves together with [b].
  List<Block> with_(Block b) => b.drive.value == '/' ? [for (final x in blocks) if (x.path == b.path || (b.loop || b.partition) && _loopOf(x) == _loopOf(b)) x] : [for (final x in blocks) if (x.drive == b.drive) x];

  /// "loop0" of "/dev/loop0p1".
  static String _loopOf(Block b) => RegExp(r'^/dev/loop\d+').firstMatch(b.device)?[0] ?? b.device;

  String driveName(Block b) {
    final d = drive(b);
    final s = [d['Vendor']?.asString() ?? '', d['Model']?.asString() ?? ''].where((s) => s.trim().isNotEmpty).join(' ').trim();
    return s.isEmpty ? p.basename(b.device) : s;
  }

  static Future<List<DBusValue>> ask(DBusObjectPath at, String interface, String method, [List<DBusValue> values = const []]) async =>
      (await Linux.system.callMethod(
              destination: name, path: at, interface: '$name.$interface', name: method, values: [...values, DBusDict.stringVariant(const {})], allowInteractiveAuthorization: true))
          .returnValues;
}

class LinuxDrives {
  static Future<List<Volume>> volumes() async {
    final mounts = [for (final m in Mount.all()) if (m.shown) m];
    // The system can be a sealed image without free space; what people save is beside it.
    final space = await Isolate.run(() => {for (final m in mounts) if (!m.network) m.path: diskSpace(m.path == '/' ? Linux.home : m.path)});
    final disks = await UDisks.look();
    final out = <Volume>[];
    final seen = <String>{};
    for (final m in mounts) {
      final b = disks?.mountedAt(m.path);
      // Btrfs shows one drive at several places.
      if (m.path != '/' && !m.media && !m.network && !seen.add(m.source)) continue;
      if (m.path == '/') seen.add(m.source);
      final (free, total) = space[m.path] ?? (0, 0);
      out.add(Volume(
          m.path,
          m.path == '/' ? _systemName() : (b != null && b.label.isNotEmpty ? b.label : p.basename(m.path)),
          free,
          total,
          removable: m.path != '/' && !m.network && (b == null ? _usb(m.source) : !b.system || b.loop && m.media),
          network: m.network,
          disk: b == null || b.drive.value == '/' ? '' : b.drive.value,
          remote: m.network ? m.source : ''));
    }
    out.sort((a, b) => a.path == '/' ? -1 : b.path == '/' ? 1 : 0);
    return [...out, ...await _gvfs()];
  }

  static String _systemName() {
    try {
      final m = RegExp(r'^NAME="?([^"\n]+)', multiLine: true).firstMatch(File('/etc/os-release').readAsStringSync());
      return m?[1] ?? 'Linux';
    } on FileSystemException {
      return 'Linux';
    }
  }

  static bool _usb(String source) {
    try {
      final name = p.basename(File(source).resolveSymbolicLinksSync());
      return Directory('/sys/class/block/$name').resolveSymbolicLinksSync().contains('/usb');
    } on FileSystemException {
      return false;
    }
  }

  static String get _gvfsRoot => p.join(Platform.environment['XDG_RUNTIME_DIR'] ?? '/run/user/${Linux.uid}', 'gvfs');

  /// Servers and phones that GNOME's and other desktops' own file manager opened.
  static Future<List<Volume>> _gvfs() async {
    try {
      final all = await Directory(_gvfsRoot).list(followLinks: false).toList().timeout(const Duration(seconds: 3));
      return [for (final e in all) ?gvfsVolume(e.path)];
    } catch (_) {
      return const [];
    }
  }

  /// "smb-share:server=nas,share=photos" and the like.
  static Volume? gvfsVolume(String path) {
    final name = p.basename(path), i = name.indexOf(':');
    if (i < 1) return null;
    final kind = name.substring(0, i);
    final facts = <String, String>{};
    for (final x in name.substring(i + 1).split(',')) {
      final e = x.indexOf('=');
      if (e < 1) continue;
      try {
        facts[x.substring(0, e)] = Uri.decodeComponent(x.substring(e + 1));
      } on ArgumentError {
        facts[x.substring(0, e)] = x.substring(e + 1);
      }
    }
    final host = facts['server'] ?? facts['host'] ?? '', share = facts['share'] ?? '';
    final here = const {'mtp', 'gphoto2', 'afc'}.contains(kind);
    final label = share.isNotEmpty ? '$share ($host)' : (host.isEmpty ? kind : host.replaceAll('_', here ? ' ' : '_'));
    return Volume(path, label, 0, 0, removable: here, network: !here, remote: here ? '' : [host, if (share.isNotEmpty) share].join('/'));
  }

  /// Unmounts everything on the disk and switches it off, or lets go of a server.
  static Future<EjectResult> eject(Volume v) async {
    if (v.path.startsWith('$_gvfsRoot/')) return _run('gio', ['mount', '-u', v.path], v.path);
    final disks = await UDisks.look();
    final b = disks?.mountedAt(v.path);
    if (b == null) return _run('umount', [v.path], v.path);
    final all = disks!.with_(b);
    try {
      for (final x in all) {
        for (final m in x.mounts) {
          try {
            await UDisks.ask(x.path, 'Filesystem', 'Unmount');
          } on DBusMethodResponseException catch (e) {
            if (_error(e).endsWith('.DeviceBusy') || '$e'.contains('target is busy')) return EjectResult(EjectState.busy, by: await _user(m));
            rethrow;
          }
        }
      }
      for (final x in all) {
        if (x.encrypted) await UDisks.ask(x.path, 'Encrypted', 'Lock').then((_) {}, onError: (Object _) {});
        if (x.loop) await UDisks.ask(x.path, 'Loop', 'Delete').then((_) {}, onError: (Object _) {});
      }
    } on DBusMethodResponseException catch (e) {
      return EjectResult(EjectState.failed, why: errorText(e));
    }
    // It is safe to unplug by now; not every drive can do more.
    final d = disks.drive(b);
    try {
      if (d['Ejectable']?.asBoolean() ?? false) await UDisks.ask(b.drive, 'Drive', 'Eject');
      if (d['CanPowerOff']?.asBoolean() ?? false) await UDisks.ask(b.drive, 'Drive', 'PowerOff');
    } on DBusMethodResponseException catch (e) {
      debugPrint('eject: $e');
    }
    return const EjectResult(EjectState.ok);
  }

  static String _error(DBusMethodResponseException e) => e.response.errorName;

  /// What a service says went wrong, without the name of the error.
  static String errorText(DBusMethodResponseException e) {
    final v = e.response.values;
    return v.isNotEmpty && v.first is DBusString ? v.first.asString() : e.response.errorName;
  }

  static Future<EjectResult> _run(String program, List<String> args, String path) async {
    try {
      final r = await Process.run(program, args, environment: {'LC_ALL': 'C.UTF-8'});
      if (r.exitCode == 0) return const EjectResult(EjectState.ok);
      final why = '${r.stderr}'.trim();
      return why.contains('busy') ? EjectResult(EjectState.busy, by: await _user(path)) : EjectResult(EjectState.failed, why: why);
    } on ProcessException catch (e) {
      return EjectResult(EjectState.failed, why: e.message);
    }
  }

  /// The program that has something open below [path], if it is the person's own.
  static Future<String> _user(String path) => Isolate.run(() {
        bool inside(String link) {
          try {
            final t = Link(link).targetSync();
            return t == path || t.startsWith('$path/');
          } on FileSystemException {
            return false;
          }
        }

        for (final d in Directory('/proc').listSync().whereType<Directory>()) {
          if (int.tryParse(p.basename(d.path)) == null || p.basename(d.path) == '$pid') continue;
          try {
            if (inside('${d.path}/cwd') || Directory('${d.path}/fd').listSync(followLinks: false).any((f) => inside(f.path))) {
              return File('${d.path}/comm').readAsStringSync().trim();
            }
          } on FileSystemException {
            // Someone else's.
          }
        }
        return '';
      });

  /// Tells when something is mounted or unmounted. Reading the list costs next
  /// to nothing, and it knows more than any one service.
  static Timer watch(void Function() changed) {
    String now() {
      try {
        final servers = Directory(_gvfsRoot).existsSync() ? ([for (final e in Directory(_gvfsRoot).listSync(followLinks: false)) e.path]..sort()) : const <String>[];
        return [for (final m in Mount.all()) if (m.shown) '${m.path}\n${m.source}', ...servers].join('\n');
      } on FileSystemException {
        return '';
      }
    }

    var last = now();
    return Timer.periodic(const Duration(seconds: 2), (_) {
      final n = now();
      if (n == last) return;
      last = n;
      changed();
    });
  }
}
