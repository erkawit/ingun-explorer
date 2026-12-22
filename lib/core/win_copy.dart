import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _ProgressN = Uint32 Function(Int64 total, Int64 done, Int64, Int64, Uint32, Uint32, Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _CopyN = Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<NativeFunction<_ProgressN>>, Pointer<Void>, Pointer<Int32>, Uint32);
typedef _CopyD = int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<NativeFunction<_ProgressN>>, Pointer<Void>, Pointer<Int32>, int);

/// Native flag CopyFileEx polls, so cancelling works in the middle of a file.
class CancelFlag {
  final Pointer<Int32> ptr = calloc<Int32>();
  bool _freed = false;
  void set() {
    if (!_freed) ptr.value = 1;
  }

  void free() {
    if (_freed) return;
    _freed = true;
    calloc.free(ptr);
  }
}

/// Copies one file with the Windows kernel copy, which picks the best buffer
/// sizes, clones blocks on ReFS and lets file servers copy on their side.
/// Returns false when cancelled.
Future<bool> winCopy(String from, String to, CancelFlag cancel, void Function(int done) onProgress) async {
  // Large files run through a short-lived isolate, keeping the job's own
  // loop free to report progress and hear "cancel".
  final size = File(from).lengthSync();
  if (size < 4 * 1024 * 1024) {
    final code = _copy(from, to, cancel.ptr, nullptr);
    if (code == 0) onProgress(size);
    return _check(code, from);
  }
  final done = calloc<Int64>();
  try {
    final flag = cancel.ptr.address, addr = done.address;
    final fut = _spawn(from, to, flag, addr);
    var finished = false;
    int code = 0;
    final tracked = fut.then((c) {
      code = c;
      finished = true;
    });
    while (!finished) {
      await Future.any([tracked, Future<void>.delayed(const Duration(milliseconds: 150))]);
      onProgress(done.value);
    }
    if (code == 0) onProgress(size);
    return _check(code, from);
  } finally {
    calloc.free(done);
  }
}

bool _check(int code, String path) {
  if (code == 0) return true;
  if (code == 1235) return false; // ERROR_REQUEST_ABORTED
  throw FileSystemException('Copy failed', path, OSError(_message(code), code));
}

String _message(int code) => switch (code) {
      5 => 'Access denied',
      32 => 'The file is in use by another program',
      39 || 112 => 'The disk is full',
      _ => 'Windows error $code',
    };

int _copy(String from, String to, Pointer<Int32> cancel, Pointer<Int64> done) {
  final k = DynamicLibrary.open('kernel32.dll');
  final copy = k.lookupFunction<_CopyN, _CopyD>('CopyFileExW');
  final err = k.lookupFunction<Uint32 Function(), int Function()>('GetLastError', isLeaf: true);
  final a = from.toNativeUtf16(), b = to.toNativeUtf16();
  NativeCallable<_ProgressN>? cb;
  if (done != nullptr) {
    cb = NativeCallable<_ProgressN>.isolateLocal(
        (int total, int n, int _, int _, int _, int _, Pointer<Void> _, Pointer<Void> _, Pointer<Void> _) {
      done.value = n;
      return 0;
    }, exceptionalReturn: 0);
  }
  try {
    final ok = copy(a, b, cb?.nativeFunction ?? nullptr, nullptr, cancel, 0);
    if (ok != 0) return 0;
    final c = err();
    return c == 0 ? -1 : c;
  } finally {
    cb?.close();
    malloc.free(a);
    malloc.free(b);
  }
}

Future<int> _spawn(String from, String to, int flag, int done) =>
    Isolate.run(() => _copy(from, to, Pointer<Int32>.fromAddress(flag), Pointer<Int64>.fromAddress(done)));
