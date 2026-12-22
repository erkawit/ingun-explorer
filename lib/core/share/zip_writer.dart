import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../local_fs.dart';
import '../vfs.dart';

class ShareCancelled implements Exception {}

/// Lets a person stop something that is under way.
class CancelToken {
  bool cancelled = false;
  final _hooks = <void Function()>[];

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    for (final f in _hooks) {
      f();
    }
  }

  /// Runs [f] when cancelled, at once if that already happened.
  void onCancel(void Function() f) => cancelled ? f() : _hooks.add(f);
  void check() {
    if (cancelled) throw ShareCancelled();
  }
}

/// A name in [dir] that nothing uses yet.
String freePath(String dir, String name) {
  final ext = p.extension(name), stem = p.basenameWithoutExtension(name);
  var out = p.join(dir, name);
  for (var i = 2; FileSystemEntity.typeSync(longPath(out)) != FileSystemEntityType.notFound; i++) {
    out = p.join(dir, '$stem ($i)$ext');
  }
  return out;
}

/// The archive's name for [paths]: the file or folder itself, or where several came from.
String zipName(List<String> paths) {
  if (paths.length == 1) {
    final isDir = FileSystemEntity.isDirectorySync(longPath(paths.first));
    return '${isDir ? p.basename(paths.first) : p.basenameWithoutExtension(paths.first)}.zip';
  }
  final parent = p.basename(p.dirname(paths.first));
  return '${parent.isEmpty || parent.contains(RegExp(r'[\\/:]')) ? 'Archive' : parent}.zip';
}

/// Packs files and folders into [target], away from the UI and in small
/// pieces, so an archive of any size needs only a few MB of memory.
Future<void> zipFiles(List<String> paths, String target, {void Function(double)? progress, CancelToken? cancel}) async {
  final port = ReceivePort();
  final done = Completer<void>();
  SendPort? control;
  port.listen((m) {
    switch (m) {
      case SendPort s:
        control = s;
        if (cancel?.cancelled ?? false) s.send(null);
      case double d:
        progress?.call(d);
      case true:
        done.complete();
      case false:
        done.completeError(ShareCancelled());
      case String s:
        done.completeError(VfsException(s));
      default:
        // Only an isolate that died without a word gets here.
        if (!done.isCompleted) done.completeError(VfsException('Could not make the archive'));
    }
  });
  cancel?.onCancel(() => control?.send(null));
  await Isolate.spawn(_run, (port.sendPort, paths, target), onExit: port.sendPort);
  try {
    await done.future;
  } finally {
    port.close();
  }
}

Future<void> _run((SendPort, List<String>, String) a) async {
  final (out, paths, target) = a;
  final stop = ReceivePort();
  var stopped = false;
  stop.listen((_) => stopped = true);
  out.send(stop.sendPort);
  final part = File(longPath('$target.ingunpart'));
  Object? result;
  try {
    final w = _ZipWriter(await part.open(mode: FileMode.write), (d) => out.send(d), () => stopped);
    try {
      await w.addAll(paths);
      w.finish();
    } finally {
      w.file.closeSync();
    }
    part.renameSync(longPath(target));
    result = true;
  } catch (e) {
    try {
      part.deleteSync();
    } on FileSystemException {
      // Never came to be.
    }
    result = e is ShareCancelled ? false : describeError(e);
  }
  stop.close();
  out.send(result);
}

/// Files that are packed already only cost time to pack again.
const _packed = {
  'zip', '7z', 'rar', 'gz', 'xz', 'zst', 'bz2', 'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'avif', 'mp4', 'mkv', 'mov', 'webm', 'm4v', '3gp',
  'mp3', 'm4a', 'ogg', 'opus', 'aac', 'flac', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'apk', 'jar', 'epub', 'dmg',
};

const _wide = 0xFFFFFFFF;

class _Made {
  _Made(this.name, this.at, this.crc, this.packed, this.size, this.method, this.time, this.mode);
  final Uint8List name;
  final int at, crc, packed, size, method, time, mode;
}

class _ZipWriter {
  _ZipWriter(this.file, this.progress, this.stopped);
  final RandomAccessFile file;
  final void Function(double) progress;
  final bool Function() stopped;
  final _made = <_Made>[];
  final _buf = Uint8List(kChunk);
  final _tick = Stopwatch()..start();
  int _total = 0, _read = 0;

  Future<void> _breathe() async {
    if (_tick.elapsedMilliseconds < 100) return;
    _tick.reset();
    progress(_total == 0 ? 0 : min(1, _read / _total));
    // Lets a request to stop come in.
    await Future<void>.delayed(Duration.zero);
    if (stopped()) throw ShareCancelled();
  }

  Future<void> addAll(List<String> paths) async {
    final files = <(String, String, FileStat)>[];
    for (final root in paths) {
      final stack = [(root, p.basename(root))];
      while (stack.isNotEmpty) {
        final (path, name) = stack.removeLast();
        await _breathe();
        final s = FileStat.statSync(longPath(path));
        if (s.type == FileSystemEntityType.directory) {
          files.add((path, '$name/', s));
          for (final e in Directory(longPath(path)).listSync(followLinks: false)) {
            // A link inside a folder could lead back into it.
            if (e is! Link) stack.add((p.join(path, p.basename(e.path)), '$name/${p.basename(e.path)}'));
          }
        } else if (s.type == FileSystemEntityType.notFound) {
          throw VfsException('File not found: $path');
        } else {
          files.add((path, name, s));
          _total += s.size;
        }
      }
    }
    for (final (path, name, s) in files) {
      await _add(path, name, s);
    }
  }

  Future<void> _add(String path, String name, FileStat s) async {
    final isDir = name.endsWith('/');
    final bytes = utf8.encode(name);
    final at = file.positionSync();
    final t = s.modified;
    final time = t.year < 1980 ? 0x210000 : (t.year - 1980) << 25 | t.month << 21 | t.day << 16 | t.hour << 11 | t.minute << 5 | t.second >> 1;
    final method = isDir || s.size == 0 || _packed.contains(p.extension(name).replaceFirst('.', '').toLowerCase()) ? 0 : 8;
    // Room for the long form has to be left before the packed size is known.
    final long = s.size > 0xF0000000;
    _local(bytes, method, time, 0, 0, 0, long);
    var crc = _wide, size = 0, packed = 0;
    if (!isDir) {
      final f = File(longPath(path)).openSync();
      try {
        final z = method == 8 ? RawZLibFilter.deflateFilter(raw: true) : null;
        void drain({bool end = false}) {
          while (true) {
            final o = z!.processed(flush: false, end: end);
            if (o == null) break;
            packed += o.length;
            file.writeFromSync(o);
          }
        }

        while (true) {
          final n = f.readIntoSync(_buf);
          if (n == 0) break;
          crc = _crc(crc, _buf, n);
          size += n;
          _read += n;
          if (z == null) {
            packed += n;
            file.writeFromSync(_buf, 0, n);
          } else {
            z.process(_buf, 0, n);
            drain();
          }
          await _breathe();
        }
        if (z != null) drain(end: true);
      } finally {
        f.closeSync();
      }
      if (!long && (size >= _wide || packed >= _wide)) throw VfsException('The file changed while it was read: $path');
    }
    crc ^= _wide;
    final end = file.positionSync();
    file.setPositionSync(at);
    _local(bytes, method, time, crc, packed, size, long);
    file.setPositionSync(end);
    _made.add(_Made(bytes, at, crc, packed, size, method, time, s.mode & 0xFFFF | (isDir ? 0x4000 : 0x8000)));
  }

  void _local(Uint8List name, int method, int time, int crc, int packed, int size, bool long) {
    final b = _Bytes()
      ..u32(0x04034b50)
      ..u16(long ? 45 : 20)
      ..u16(0x800) // names are UTF-8
      ..u16(method)
      ..u32(time)
      ..u32(crc)
      ..u32(long ? _wide : packed)
      ..u32(long ? _wide : size)
      ..u16(name.length)
      ..u16(long ? 20 : 0)
      ..add(name);
    if (long) {
      b
        ..u16(1)
        ..u16(16)
        ..u64(size)
        ..u64(packed);
    }
    file.writeFromSync(b.take());
  }

  void finish() {
    final start = file.positionSync();
    for (final m in _made) {
      final extra = _Bytes();
      if (m.size >= _wide) extra.u64(m.size);
      if (m.packed >= _wide) extra.u64(m.packed);
      if (m.at >= _wide) extra.u64(m.at);
      final e = extra.take();
      final b = _Bytes()
        ..u32(0x02014b50)
        ..u16(3 << 8 | 45) // made on Unix, which is what gives the mode below a meaning
        ..u16(e.isEmpty ? 20 : 45)
        ..u16(0x800)
        ..u16(m.method)
        ..u32(m.time)
        ..u32(m.crc)
        ..u32(min(m.packed, _wide))
        ..u32(min(m.size, _wide))
        ..u16(m.name.length)
        ..u16(e.isEmpty ? 0 : e.length + 4)
        ..u16(0)
        ..u16(0)
        ..u16(0)
        ..u32(m.mode << 16 | (m.mode & 0x4000 != 0 ? 0x10 : 0))
        ..u32(min(m.at, _wide))
        ..add(m.name);
      if (e.isNotEmpty) {
        b
          ..u16(1)
          ..u16(e.length)
          ..add(e);
      }
      file.writeFromSync(b.take());
    }
    final end = file.positionSync(), n = _made.length;
    final b = _Bytes();
    if (n >= 0xFFFF || end >= _wide) {
      b
        ..u32(0x06064b50)
        ..u64(44)
        ..u16(3 << 8 | 45)
        ..u16(45)
        ..u32(0)
        ..u32(0)
        ..u64(n)
        ..u64(n)
        ..u64(end - start)
        ..u64(start)
        ..u32(0x07064b50)
        ..u32(0)
        ..u64(end)
        ..u32(1);
    }
    b
      ..u32(0x06054b50)
      ..u16(0)
      ..u16(0)
      ..u16(min(n, 0xFFFF))
      ..u16(min(n, 0xFFFF))
      ..u32(min(end - start, _wide))
      ..u32(min(start, _wide))
      ..u16(0);
    file.writeFromSync(b.take());
  }
}

class _Bytes {
  final _b = BytesBuilder();
  void u16(int v) => _b.add([v & 255, v >> 8 & 255]);
  void u32(int v) {
    u16(v);
    u16(v >> 16);
  }

  void u64(int v) {
    u32(v);
    u32(v >> 32);
  }

  void add(List<int> x) => _b.add(x);
  Uint8List take() => _b.takeBytes();
}

final Uint32List _table = () {
  final t = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    t[i] = c;
  }
  return t;
}();

int _crc(int c, Uint8List b, int n) {
  final t = _table;
  for (var i = 0; i < n; i++) {
    c = t[(c ^ b[i]) & 255] ^ (c >> 8);
  }
  return c;
}
