// Writes the drive that lib/core/usb_layout.dart lays out into a file:
//   dart run tool/ci/usb_layout.dart IMAGE OUT SIZE [LIMIT PART]
// An OUT that ends in .map gets the list of pieces instead. With LIMIT, smaller
// files than those over 4 GB are split, into parts of PART bytes.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:typed_data';

import 'package:ingun_explorer/core/usb_layout.dart';

void main(List<String> a) {
  final map = a[1].endsWith('.map');
  final size = int.parse(a[2]);
  final layout = a.length > 4 ? UsbLayout.of(a[0], drive: size, limit: int.parse(a[3]), part: int.parse(a[4])) : UsbLayout.of(a[0], drive: size);
  if (layout == null) {
    print('Computers do not start from this image');
    exit(1);
  }
  final list = layout.encode();
  final out = File(a[1]).openSync(mode: FileMode.write);
  if (map) {
    out.writeFromSync(list);
  } else {
    final d = ByteData.sublistView(list), image = File(a[0]).openSync();
    final count = d.getUint64(8, Endian.little);
    var at = 0;
    for (var i = 24; i < 24 + count * 24; i += 24) {
      final n = d.getUint64(i, Endian.little), from = d.getUint64(i + 8, Endian.little), kind = d.getUint64(i + 16, Endian.little);
      out.setPositionSync(at);
      for (var done = 0; done < n && kind != 0;) {
        final step = n - done < 4 << 20 ? n - done : 4 << 20;
        if (kind == 2) {
          out.writeFromSync(list, from + done, from + done + step);
        } else {
          image.setPositionSync(from + done);
          out.writeFromSync(image.readSync(step));
        }
        done += step;
      }
      at += n;
    }
    if (at != layout.size) throw StateError('$at, not ${layout.size}');
    out.truncateSync(size);
    print('${layout.size} bytes in $count pieces');
  }
  out.closeSync();
}
