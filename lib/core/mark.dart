import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'local_fs.dart';

typedef _SetN = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Size, Uint32, Int32);
typedef _SetD = int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int, int, int);

final _setxattr = DynamicLibrary.process().lookupFunction<_SetN, _SetD>('setxattr');

/// Notes that a file came from another device, the way browsers do for
/// downloads, so that Windows and macOS check it before it runs. Disks that
/// cannot hold the note, such as FAT ones, go without.
void markForeign(String path) {
  if (Platform.isWindows) {
    try {
      File('${longPath(path)}:Zone.Identifier').writeAsStringSync('[ZoneTransfer]\r\nZoneId=3\r\n');
    } on FileSystemException {
      // See above.
    }
  } else if (Platform.isMacOS) {
    using((a) {
      final now = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toRadixString(16);
      final value = '0081;$now;IngUn Explorer;';
      _setxattr(path.toNativeUtf8(allocator: a), 'com.apple.quarantine'.toNativeUtf8(allocator: a), value.toNativeUtf8(allocator: a), value.length, 0, 0);
    });
  }
}
