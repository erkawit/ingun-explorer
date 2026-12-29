import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'linux/system.dart';
import 'linux/trash.dart';
import 'native.dart';

/// Something in the bin that can be put back.
class Trashed {
  Trashed(this.original, this.stored, this.info, this.when);

  /// Where it was, where it is now, and the bookkeeping file beside it.
  final String original, stored, info;
  final int when;
}

/// Windows, Mac and Linux use the system's own bin. Android has none for plain files, so
/// deleted items wait in a hidden folder on the same storage.
class Trash {
  static const folder = '.IngUnTrash';

  /// Storage roots on Android, set at start.
  static List<String> volumes = [];

  static String _volumeOf(String path) {
    var best = '';
    for (final v in volumes) {
      if (p.isWithin(v, path) && v.length > best.length) best = v;
    }
    // Ordinary users cannot write at the top of a Linux disk.
    return best.isEmpty || best == '/' ? p.dirname(path) : best;
  }

  /// Whether [path] is somewhere with a bin. Windows keeps none on network
  /// drives and memory sticks: "recycling" there destroys the file.
  static bool has(String path) {
    if (Linux.on) return LinuxTrash().has(path);
    if (!Platform.isWindows) return true;
    final type = DynamicLibrary.open('kernel32.dll').lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetDriveTypeW');
    final root = p.rootPrefix(path);
    final r = (root.endsWith(r'\') ? root : '$root\\').toNativeUtf16();
    try {
      return type(r) == 3; // DRIVE_FIXED
    } finally {
      malloc.free(r);
    }
  }

  static Future<List<Trashed>> put(List<String> paths) async {
    if (Linux.on) return LinuxTrash().put(paths);
    if (Platform.isMacOS) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final where = await Native.macTrash(paths);
      return [for (final (i, x) in where.indexed) Trashed(paths[i], x, '', now)];
    }
    if (Platform.isWindows) {
      final before = DateTime.now().millisecondsSinceEpoch - 2000;
      final code = await Isolate.run(() => _recycle(paths));
      if (code != 0) throw FileSystemException('Windows could not delete the files (code $code)');
      final wanted = {for (final x in paths) x.toLowerCase()};
      final roots = paths.map((x) => p.rootPrefix(x)).toSet();
      // Another program, such as a virus scanner, can hold a new record for a moment.
      for (var tries = 1;; tries++) {
        final seen = <String>{};
        final found = [
          for (final t in await _windowsBin(roots))
            if (t.when >= before && wanted.contains(t.original.toLowerCase()) && seen.add(t.original.toLowerCase())) t
        ];
        if (found.length >= wanted.length || tries == 5) return found;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    final out = <Trashed>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < paths.length; i++) {
      final src = paths[i];
      final bin = Directory(p.join(_volumeOf(src), folder))..createSync(recursive: true);
      final nomedia = File(p.join(bin.path, '.nomedia'));
      if (!nomedia.existsSync()) nomedia.createSync();
      final id = '${now}_$i';
      final stored = p.join(bin.path, id), info = '$stored.json';
      File(info).writeAsStringSync(jsonEncode({'path': src, 'when': now}));
      try {
        _move(src, stored);
      } catch (_) {
        File(info).deleteSync();
        rethrow;
      }
      out.add(Trashed(src, stored, info, now));
    }
    return out;
  }

  static void _move(String a, String b) {
    if (Platform.isLinux) return moveItem(a, b);
    if (FileSystemEntity.isDirectorySync(a)) {
      Directory(a).renameSync(b);
    } else {
      File(a).renameSync(b);
    }
  }

  static Future<void> restore(Trashed t) async {
    if (FileSystemEntity.typeSync(t.original) != FileSystemEntityType.notFound) {
      throw FileSystemException('Already exists', t.original);
    }
    Directory(p.dirname(t.original)).createSync(recursive: true);
    try {
      _move(t.stored, t.original);
    } on FileSystemException catch (e) {
      // 1 = not permitted: a Mac guards the Trash itself.
      if (Platform.isMacOS && e.osError?.errorCode == 1) {
        throw const FileSystemException('Allow IngUn Explorer in System Settings > Privacy & Security > Full Disk Access');
      }
      rethrow;
    }
    if (t.info.isEmpty) return;
    try {
      File(t.info).deleteSync();
    } catch (_) {}
  }

  static Future<List<Trashed>> list() async {
    if (Linux.on) return LinuxTrash().list();
    if (Platform.isWindows || Platform.isMacOS) return [];
    final out = <Trashed>[];
    for (final v in volumes) {
      final d = Directory(p.join(v, folder));
      if (!d.existsSync()) continue;
      for (final f in d.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
        try {
          final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
          out.add(Trashed(j['path'] as String, f.path.substring(0, f.path.length - 5), f.path, j['when'] as int));
        } catch (_) {}
      }
    }
    out.sort((a, b) => b.when.compareTo(a.when));
    return out;
  }

  static Future<void> purge(Trashed t) => Isolate.run(() {
        if (FileSystemEntity.isLinkSync(t.stored)) {
          Link(t.stored).deleteSync();
        } else if (FileSystemEntity.isDirectorySync(t.stored)) {
          Directory(t.stored).deleteSync(recursive: true);
        } else if (File(t.stored).existsSync()) {
          File(t.stored).deleteSync();
        }
        if (File(t.info).existsSync()) File(t.info).deleteSync();
      });

  /// Reads the bin's own records ($I files) to learn what went where.
  static Future<List<Trashed>> _windowsBin(Set<String> roots) => Isolate.run(() {
        final out = <Trashed>[];
        for (final r in roots) {
          final bin = Directory(p.join(r, r'$Recycle.Bin'));
          List<FileSystemEntity> users;
          try {
            users = bin.listSync();
          } catch (_) {
            continue;
          }
          for (final u in users.whereType<Directory>()) {
            try {
              for (final f in u.listSync().whereType<File>()) {
                final n = p.basename(f.path);
                if (!n.startsWith(r'$I')) continue;
                try {
                  final t = parseInfo(f.readAsBytesSync(), f.path);
                  if (t != null) out.add(t);
                } catch (_) {
                  // One record that cannot be read hides no others.
                }
              }
            } catch (_) {
              // Another user's bin.
            }
          }
        }
        out.sort((a, b) => b.when.compareTo(a.when));
        return out;
      });

  static Trashed? parseInfo(Uint8List b, String infoPath) {
    if (b.length < 28) return null;
    final d = ByteData.sublistView(b);
    final v = d.getInt64(0, Endian.little);
    final when = d.getInt64(16, Endian.little) ~/ 10000 - 11644473600000;
    var at = 24;
    var max = (b.length - at) ~/ 2;
    if (v == 2) {
      max = d.getInt32(24, Endian.little);
      at = 28;
    }
    final u = <int>[];
    for (var i = 0; i < max && at + i * 2 + 1 < b.length; i++) {
      final c = d.getUint16(at + i * 2, Endian.little);
      if (c == 0) break;
      u.add(c);
    }
    final name = p.basename(infoPath);
    return Trashed(String.fromCharCodes(u), p.join(p.dirname(infoPath), r'$R' + name.substring(2)), infoPath, when);
  }

  static int _recycle(List<String> paths) {
    final fn = DynamicLibrary.open('shell32.dll')
        .lookupFunction<Int32 Function(Pointer<_FileOp>), int Function(Pointer<_FileOp>)>('SHFileOperationW');
    final joined = '${paths.join('\u0000')}\u0000';
    final from = joined.toNativeUtf16();
    final op = calloc<_FileOp>();
    try {
      op.ref
        ..func = 3 // FO_DELETE
        ..from = from
        ..flags = 0x40 | 0x10 | 0x4 | 0x400 | 0x4000; // undo, no confirm, silent, no error box, but warn when the bin cannot take it
      final r = fn(op);
      return r != 0 ? r : (op.ref.aborted != 0 ? 1223 : 0);
    } finally {
      malloc.free(from);
      calloc.free(op);
    }
  }
}

final class _FileOp extends Struct {
  external Pointer<Void> hwnd;
  @Uint32()
  external int func;
  external Pointer<Utf16> from;
  external Pointer<Utf16> to;
  @Uint16()
  external int flags;
  @Int32()
  external int aborted;
  external Pointer<Void> map;
  external Pointer<Utf16> title;
}
