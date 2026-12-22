import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'vfs.dart';

/// Chunk used for every local read and write: large enough for disk
/// throughput, small enough that many transfers fit in a few MB.
const int kChunk = 512 * 1024;

/// Windows refuses paths over 260 characters unless they carry this prefix.
String longPath(String path) {
  if (!Platform.isWindows || path.length < 248 || path.startsWith(r'\\?\')) return path;
  final n = p.normalize(p.absolute(path));
  return n.startsWith(r'\\') ? r'\\?\UNC\' + n.substring(2) : r'\\?\' + n;
}

class LocalVfs extends Vfs {
  @override
  String join(String dir, String name) => p.join(dir, name);
  @override
  String parent(String path) => p.dirname(path);

  @override
  Future<List<Entry>> list(String path) async => listSync(path);

  /// Call off the UI isolate: one stat per file adds up in huge folders.
  static List<Entry> listSync(String path) {
    final out = <Entry>[];
    for (final e in Directory(longPath(path)).listSync(followLinks: true)) {
      final name = p.basename(e.path);
      final s = FileStat.statSync(e.path);
      final isDir = e is Directory || s.type == FileSystemEntityType.directory;
      out.add(Entry(p.join(path, name), name, isDir, isDir ? 0 : (s.size < 0 ? 0 : s.size),
          s.type == FileSystemEntityType.notFound ? 0 : s.modified.millisecondsSinceEpoch,
          hidden: isHiddenName(name)));
    }
    return out;
  }

  static bool isHiddenName(String n) =>
      n.startsWith('.') ||
      n.startsWith(r'$') ||
      (Platform.isWindows &&
          const {'desktop.ini', 'thumbs.db', 'system volume information', 'pagefile.sys', 'hiberfil.sys', 'swapfile.sys', 'dumpstack.log.tmp'}
              .contains(n.toLowerCase()));

  @override
  Future<Entry?> stat(String path) async {
    final s = await FileStat.stat(longPath(path));
    if (s.type == FileSystemEntityType.notFound) return null;
    final isDir = s.type == FileSystemEntityType.directory;
    final base = p.basename(path);
    return Entry(path, base.isEmpty ? path : base, isDir, isDir ? 0 : s.size, s.modified.millisecondsSinceEpoch,
        hidden: isHiddenName(base));
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) async* {
    final f = await File(longPath(path)).open();
    try {
      if (start > 0) await f.setPosition(start);
      while (true) {
        final b = await f.read(kChunk);
        if (b.isEmpty) break;
        yield b;
      }
    } finally {
      await f.close();
    }
  }

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) async {
    final f = await File(longPath(path)).open(mode: start > 0 ? FileMode.append : FileMode.write);
    final buf = Uint8List(kChunk);
    var used = 0;
    try {
      if (start > 0) {
        await f.truncate(start);
        await f.setPosition(start);
      }
      // Network data arrives in small pieces; gather them so the disk sees
      // few large writes.
      await for (final d in data) {
        if (d.length >= kChunk) {
          if (used > 0) await f.writeFrom(buf, 0, used);
          used = 0;
          await f.writeFrom(d);
          continue;
        }
        if (used + d.length > kChunk) {
          await f.writeFrom(buf, 0, used);
          used = 0;
        }
        buf.setRange(used, used + d.length, d);
        used += d.length;
      }
    } finally {
      try {
        if (used > 0) await f.writeFrom(buf, 0, used);
      } finally {
        await f.close();
      }
    }
  }

  @override
  Future<void> mkdir(String path) async {
    await Directory(longPath(path)).create(recursive: true);
  }

  @override
  Future<void> rename(String from, String to) async {
    if (await FileSystemEntity.isDirectory(longPath(from))) {
      await Directory(longPath(from)).rename(longPath(to));
    } else {
      await File(longPath(from)).rename(longPath(to));
    }
  }

  @override
  Future<void> delete(Entry e) async {
    final path = longPath(e.path);
    // A link is removed itself; what it points to must survive.
    if (await FileSystemEntity.isLink(path)) {
      await Link(path).delete();
    } else if (e.isDir) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
  }
}
