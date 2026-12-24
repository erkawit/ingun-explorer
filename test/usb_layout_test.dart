import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/burn.dart';
import 'package:ingun_explorer/core/usb_layout.dart';
import 'package:path/path.dart' as p;

/// What a list of pieces puts on the drive.
Uint8List drive(UsbLayout l, Uint8List image) {
  final list = l.encode(), d = ByteData.sublistView(list), out = BytesBuilder();
  for (var i = 0; i < d.getUint64(8, Endian.little); i++) {
    final [n, from, kind] = [for (var k = 0; k < 3; k++) d.getUint64(24 + i * 24 + k * 8, Endian.little)];
    out.add(kind == 0 ? Uint8List(n) : Uint8List.sublistView(kind == 1 ? image : list, from, from + n));
  }
  expect(out.length, l.size);
  return out.takeBytes();
}

/// Reads the files of the FAT32 partition, by their long names.
Map<String, Uint8List> files(Uint8List b) {
  final d = ByteData.sublistView(b);
  int u16(int at) => d.getUint16(at, Endian.little);
  int u32(int at) => d.getUint32(at, Endian.little);
  expect([u16(510), b[450]], [0xAA55, 0x0C]);
  final part = u32(454) * 512;
  expect(String.fromCharCodes(b, part + 82, part + 90), 'FAT32   ');
  final cluster = b[part + 13] * 512, fat = part + u16(part + 14) * 512, data = fat + 2 * u32(part + 36) * 512;
  expect(data % (1 << 20), 0);
  Uint8List chain(int at) {
    final out = BytesBuilder();
    for (; at >= 2 && at < 0x0FFFFFF8; at = u32(fat + at * 4)) {
      out.add(Uint8List.sublistView(b, data + (at - 2) * cluster, data + (at - 1) * cluster));
    }
    return out.takeBytes();
  }

  final out = <String, Uint8List>{};
  void folder(String path, int at) {
    final l = chain(at), e = ByteData.sublistView(l);
    var name = <int>[];
    final short = <String>{};
    for (var i = 0; i < l.length && l[i] != 0; i += 32) {
      if (l[i + 11] == 0x0F) {
        name = [for (final k in const [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30]) e.getUint16(i + k, Endian.little), ...name];
        continue;
      }
      if (l[i + 11] == 8 || l[i] == 0x2E) continue;
      expect(short.add(String.fromCharCodes(l, i, i + 11)), isTrue, reason: 'old names are different from each other');
      final full = p.posix.join(path, String.fromCharCodes(name.takeWhile((c) => c != 0)));
      name = [];
      final start = e.getUint16(i + 20, Endian.little) << 16 | e.getUint16(i + 26, Endian.little);
      l[i + 11] == 0x10 ? folder(full, start) : out[full] = Uint8List.sublistView(chain(start), 0, e.getUint32(i + 28, Endian.little));
    }
  }

  folder('', u32(part + 44));
  return out;
}

void main() {
  late Directory tmp;
  late File iso;
  late Uint8List image;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    image = Uint8List.fromList(gzip.decode(File('test/data/windows.iso.gz').readAsBytesSync()));
    iso = File(p.join(tmp.path, 'w.iso'))..writeAsBytesSync(image);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the files of an installation image go on a FAT32 drive', () {
    final got = files(drive(UsbLayout.of(iso.path, drive: 300 << 20)!, image));
    expect(got, hasLength(95));
    String text(String n) => String.fromCharCodes(got[n]!);
    expect(text('EFI/Boot/bootx64.efi'), 'loader');
    expect(text('sources/empty.txt'), '');
    expect(text('sources/Long folder name/ไฟล์ ทดสอบ.txt'), 'thai');
    expect(text('sources/Long folder name/Package number 90.cab'), '90');
    expect(got['sources/install.wim'], hasLength(greaterThan(54000)));
  });

  test('an install.wim that is too large is split', () {
    final whole = files(drive(UsbLayout.of(iso.path)!, image))['sources/install.wim']!;
    final got = files(drive(UsbLayout.of(iso.path, limit: 40000, part: 25000)!, image));
    expect(got.keys, isNot(contains('sources/install.wim')));
    final parts = [got['sources/install.swm']!, got['sources/install2.swm']!, got['sources/install3.swm']!];
    var pieces = 0;
    for (final (i, x) in parts.indexed) {
      final d = ByteData.sublistView(x);
      expect(x.length, lessThanOrEqualTo(25000));
      expect([d.getUint16(40, Endian.little), d.getUint16(42, Endian.little)], [i + 1, 3]);
      final table = d.getUint64(56, Endian.little), n = d.getUint32(48, Endian.little);
      for (var at = table; at < table + n; at += 50) {
        // The same piece, found by its checksum, is the same as in the whole.
        final from = d.getUint64(at + 8, Endian.little), size = d.getUint32(at, Endian.little);
        final w = ByteData.sublistView(whole);
        var old = w.getUint64(56, Endian.little);
        while ('${whole.sublist(old + 30, old + 50)}' != '${x.sublist(at + 30, at + 50)}') {
          old += 50;
        }
        final was = w.getUint64(old + 8, Endian.little);
        expect(x.sublist(from, from + size), whole.sublist(was, was + size));
        expect(d.getUint16(at + 24, Endian.little), i + 1);
        pieces++;
      }
    }
    expect(pieces, ByteData.sublistView(whole).getUint32(48, Endian.little) ~/ 50);
  });

  test('what cannot be done is said beforehand', () async {
    expect(() => UsbLayout.of(iso.path, limit: 5000, part: 6000), throwsA(isA<LayoutError>().having((e) => e.problem, 'problem', LayoutProblem.large)));
    final look = await DiscImage.look(iso.path);
    expect([look.disc, look.drive, look.problem], [true, false, null]);
    expect(look.needs, greaterThan(image.length));
    // A download that stopped early.
    iso.writeAsBytesSync(image.sublist(0, image.length ~/ 2 ~/ 2048 * 2048));
    expect((await DiscImage.look(iso.path)).problem, LayoutProblem.cut);
    // One that starts from a USB drive as it is, such as Linux.
    iso.writeAsBytesSync([...image]..setAll(510, [0x55, 0xAA]));
    expect((await DiscImage.look(iso.path)).needs, isNull);
    // A disc with nothing to start from.
    final other = [...image];
    for (var i = 0; i + 7 < other.length; i++) {
      if (String.fromCharCodes(other, i, i + 4) == 'boot' && other[i + 4] == 0x78) other[i] = 0x63;
    }
    iso.writeAsBytesSync(other);
    final plain = await DiscImage.look(iso.path);
    expect([plain.disc, plain.needs, plain.problem], [true, null, null]);
  });
}
