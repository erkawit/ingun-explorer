import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../vfs.dart';
import 'names.dart';

typedef Folder = (int row, String path);

/// Isolates that read folders for the index, so that a slow drive or server
/// holds up nothing but its own scan. They end by themselves when idle.
class Crew {
  Crew(this.size, [this.server]);
  final int size;

  /// Where to read; null = this device. A change counts from the next isolate on.
  ConnSpec? server;

  final _free = <SendPort>[];
  final _waiting = Queue<((List<Folder>, bool), Completer<Uint8List>)>();
  final _busy = <SendPort, Completer<Uint8List>>{};
  int _started = 0;
  Timer? _idle;

  /// The entries of [folders], as written by [ListingWriter]. With [yielding],
  /// everything else on the computer goes first.
  Future<Uint8List> read(List<Folder> folders, {bool yielding = false}) {
    _idle?.cancel();
    final c = Completer<Uint8List>();
    _waiting.add(((folders, yielding), c));
    if (_free.isEmpty && _started < size) {
      _started++;
      unawaited(_hire());
    }
    _next();
    return c.future;
  }

  Future<void> _hire() async {
    final rx = ReceivePort();
    SendPort? own;
    rx.listen((m) {
      switch (m) {
        case SendPort s:
          _free.add(own = s);
        case Uint8List b:
          _free.add(own!);
          _busy.remove(own)?.complete(b);
        case null:
          rx.close();
          return;
      }
      _next();
    });
    await Isolate.spawn(_work, (rx.sendPort, server), debugName: 'names', onExit: rx.sendPort);
  }

  void _next() {
    while (_free.isNotEmpty && _waiting.isNotEmpty) {
      final s = _free.removeLast();
      final (load, c) = _waiting.removeFirst();
      _busy[s] = c;
      s.send(load);
    }
    if (_busy.isEmpty && _waiting.isEmpty) {
      _idle?.cancel();
      _idle = Timer(const Duration(seconds: 8), () {
        for (final s in _free) {
          s.send(null);
        }
        _started -= _free.length;
        _free.clear();
      });
    }
  }

  static Future<void> _work((SendPort, ConnSpec?) a) async {
    final (out, server) = a;
    final rx = ReceivePort();
    out.send(rx.sendPort);
    final vfs = server == null ? null : Vfs.open(server);
    await for (final m in rx) {
      if (m == null) break;
      final w = ListingWriter();
      final (folders, yielding) = m as (List<Folder>, bool);
      for (final (row, path) in folders) {
        w.folder(row);
        if (vfs != null) {
          await _remote(w, vfs, path);
        } else if (!Platform.isWindows || !_windows(w, path, yielding)) {
          _local(w, path);
        }
      }
      out.send(w.take());
    }
    rx.close();
    try {
      await vfs?.close();
    } catch (_) {}
  }
}

/// Folders of the system that hold nothing to find.
bool _leaveOut(String name) => name == r'$Recycle.Bin' || name == r'$RECYCLE.BIN' || name == 'System Volume Information' || name == '.IngUnTrash';

void _local(ListingWriter w, String path) {
  final List<FileSystemEntity> all;
  try {
    all = Directory(path).listSync(followLinks: false);
  } on FileSystemException {
    return w.failed(gone: !Directory(path).existsSync());
  }
  final cut = path.endsWith(Platform.pathSeparator) ? path.length : path.length + 1;
  for (final e in all) {
    final name = e.path.substring(cut);
    if (_leaveOut(name)) continue;
    if (path == '/' && const {'proc', 'sys', 'dev', 'run'}.contains(name)) continue;
    final s = FileStat.statSync(e.path);
    final isDir = s.type == FileSystemEntityType.directory;
    w.entry(name, isDir, open: e is Directory, size: isDir ? 0 : s.size, time: s.modified.millisecondsSinceEpoch ~/ 1000);
  }
}

Future<void> _remote(ListingWriter w, Vfs vfs, String path) async {
  try {
    for (final e in await vfs.list(path).timeout(const Duration(seconds: 60))) {
      w.entry(e.name, e.isDir, open: e.isDir, size: e.size, time: e.modified ~/ 1000);
    }
  } catch (_) {
    // Offline and "no such folder" look alike on many servers; the next scan
    // of the folder above tells.
    w.failed(gone: false);
  }
}

// ---- Windows: whole folders at once, sizes and dates included

final _k32 = DynamicLibrary.open('kernel32.dll');
final _open = _k32.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
final _info = _k32.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint8>, Uint32), int Function(int, int, Pointer<Uint8>, int)>('GetFileInformationByHandleEx');
final _thread = _k32.lookupFunction<IntPtr Function(), int Function()>('GetCurrentThread');
final _priority = _k32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('SetThreadPriority');
final _close = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

const _room = 256 * 1024;
// 8-byte steps, as the entries need.
final Pointer<Uint8> _buffer = malloc<Uint64>(_room ~/ 8).cast();
final _bytes = _buffer.asTypedList(_room);
final _data = ByteData.sublistView(_bytes);
final _words = Uint16List.sublistView(_bytes);

/// Reads a folder; false if this drive cannot answer that way. When [yielding],
/// both the processor and the drive serve other programs first
/// (THREAD_MODE_BACKGROUND_BEGIN). The thread does other work afterwards, so
/// that ends with each folder.
bool _windows(ListingWriter w, String path, bool yielding) {
  if (!yielding) return _listed(w, path);
  _priority(_thread(), 0x10000);
  try {
    return _listed(w, path);
  } finally {
    _priority(_thread(), 0x20000);
  }
}

bool _listed(ListingWriter w, String path) {
  final long = path.startsWith(r'\\?\') ? path : (path.startsWith(r'\\') ? '\\\\?\\UNC\\${path.substring(2)}' : '\\\\?\\$path');
  final p = long.toNativeUtf16();
  // FILE_LIST_DIRECTORY; shared with everyone; FILE_FLAG_BACKUP_SEMANTICS opens folders.
  final h = _open(p, 1, 7, nullptr, 3, 0x02000000, 0);
  malloc.free(p);
  if (h == -1) {
    w.failed(gone: !Directory(long).existsSync());
    return true;
  }
  try {
    // FileFullDirectoryRestartInfo, then FileFullDirectoryInfo until it says no.
    var any = false;
    while (_info(h, any ? 14 : 15, _buffer, _room) != 0) {
      any = true;
      for (var at = 0;;) {
        final next = _data.getUint32(at, Endian.little), attr = _data.getUint32(at + 56, Endian.little);
        final len = _data.getUint32(at + 60, Endian.little) ~/ 2, name = (at + 68) ~/ 2;
        final dots = _words[name] == 46 && (len == 1 || (len == 2 && _words[name + 1] == 46));
        if (!dots) {
          final isDir = attr & 0x10 != 0;
          final hidden = isDir && attr & 2 != 0 && _leaveOut(String.fromCharCodes(_words, name, name + len));
          if (!hidden) {
            // A link to another place would be gone through twice, or for ever.
            final link = attr & 0x400 != 0 && _data.getUint32(at + 64, Endian.little) & 0x20000000 != 0;
            // 100 ns since 1601.
            final time = _data.getInt64(at + 24, Endian.little) ~/ 10000000 - 11644473600;
            w.entry16(_words, name, len, isDir, open: isDir && !link, size: isDir ? 0 : _data.getInt64(at + 40, Endian.little), time: time);
          }
        }
        if (next == 0) break;
        at += next;
      }
    }
    return any;
  } finally {
    _close(h);
  }
}
