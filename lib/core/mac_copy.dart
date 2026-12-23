import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef _CloneN = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32);
typedef _CloneD = int Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _CopyN = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Uint32);
typedef _CopyD = int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, int);

final _clone = DynamicLibrary.process().lookupFunction<_CloneN, _CloneD>('clonefile');
final _copy = DynamicLibrary.process().lookupFunction<_CopyN, _CopyD>('copyfile');

int _with(String a, String b, int Function(Pointer<Utf8>, Pointer<Utf8>) f) {
  final x = a.toNativeUtf8(), y = b.toNativeUtf8();
  try {
    return f(x, y);
  } finally {
    malloc.free(x);
    malloc.free(y);
  }
}

/// Copies a file of any size at once by sharing its blocks, which the
/// disk format of Macs and iPhones (APFS) can do within one volume. False when it cannot.
bool macClone(String from, String to) => _with(from, to, (a, b) => _clone(a, b, 0)) == 0;

/// Carries over permissions, tags and other attributes that a plain copy of
/// the contents loses.
void macCopyAttributes(String from, String to) => _with(from, to, (a, b) => _copy(a, b, nullptr, 7)); // COPYFILE_METADATA
