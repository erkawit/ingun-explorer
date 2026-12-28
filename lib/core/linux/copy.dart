import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final _c = DynamicLibrary.process();
final _open = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Uint32,)>), int Function(Pointer<Utf8>, int, int)>('open');
final _close = _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _ioctl = _c.lookupFunction<Int32 Function(Int32, UnsignedLong, VarArgs<(Int32,)>), int Function(int, int, int)>('ioctl');
final _chmod = _c.lookupFunction<Int32 Function(Pointer<Utf8>, Uint32), int Function(Pointer<Utf8>, int)>('chmod');

/// Copies a file of any size at once by sharing its blocks, which Btrfs and
/// XFS can do within one drive. False when they cannot.
bool linuxClone(String from, String to) => using((a) {
      const closeOnExec = 0x80000, writeCreateTruncate = 0x1 | 0x40 | 0x200, ficlone = 0x40049409;
      final x = _open(from.toNativeUtf8(allocator: a), closeOnExec, 0);
      if (x < 0) return false;
      final name = to.toNativeUtf8(allocator: a);
      final y = _open(name, closeOnExec | writeCreateTruncate, 0x180);
      try {
        if (y < 0 || _ioctl(y, ficlone, x) != 0) return false;
      } finally {
        _close(x);
        if (y >= 0) _close(y);
      }
      linuxCopyMode(from, to);
      return true;
    });

/// Carries over who may read, write and run the file.
void linuxCopyMode(String from, String to) {
  final s = FileStat.statSync(from);
  if (s.type != FileSystemEntityType.notFound) using((a) => _chmod(to.toNativeUtf8(allocator: a), s.mode & 0x1FF));
}
