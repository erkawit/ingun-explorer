import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Turns an image that is made for discs, such as that of a Windows
/// installation, into a USB drive that computers start from.
///
/// Such an image does nothing on a USB drive when it is copied as it is. Its
/// files have to be on a FAT32 drive, where every UEFI computer looks for them.
/// FAT32 holds no file over 4 GB, so a larger install.wim becomes install.swm,
/// install2.swm and so on, which Windows Setup reads just as well. Microsoft
/// describes the same: "Install Windows from a USB Flash Drive".
///
/// Nothing is unpacked. The outcome is a list that says where each piece of the
/// drive comes from, and the code that writes images reads the image through it.
class UsbLayout {
  UsbLayout._(this._pieces, this._own, this.size);
  final List<_Piece> _pieces;
  final BytesBuilder _own;

  /// Bytes from the start of the drive up to the last one that matters.
  final int size;

  /// "INGUNMAP", the number of pieces, [size], and for each piece its length,
  /// where it starts and its source: 0 = zeros, 1 = the image, 2 = this file.
  /// All of them take eight bytes. Read by windows/runner/write_image.cpp,
  /// macos/Runner/Burn.swift and android/.../UsbStick.kt.
  Uint8List encode() {
    final start = 24 + _pieces.length * 24;
    final head = ByteData(start);
    head.buffer.asUint8List().setAll(0, 'INGUNMAP'.codeUnits);
    head.setUint64(8, _pieces.length, Endian.little);
    head.setUint64(16, size, Endian.little);
    var at = 24;
    for (final x in _pieces) {
      head.setUint64(at, x.length, Endian.little);
      head.setUint64(at + 8, x.from == _From.own ? start + x.at : x.at, Endian.little);
      head.setUint64(at + 16, x.from.index, Endian.little);
      at += 24;
    }
    return (BytesBuilder(copy: false)
          ..add(head.buffer.asUint8List())
          ..add(_own.toBytes()))
        .takeBytes();
  }

  /// Null when the image has no files that a computer could start from, or is
  /// none for discs. [drive]: size of the USB drive; null = as small as possible,
  /// to learn how large it has to be. [limit]: the largest file on it.
  static UsbLayout? of(String image, {int? drive, int limit = 0xFFFFFFFF, int part = 3800 * 1000 * 1000}) {
    final f = File(image).openSync();
    try {
      final disc = _Udf.open(f);
      if (disc == null || !disc.starts) return null;
      _splitLarge(f, disc.root, limit, part);
      return _Fat(disc, drive).build();
    } finally {
      f.closeSync();
    }
  }

  static bool isWindows(String image) {
    final f = File(image).openSync();
    try {
      return _Udf.open(f)?.windows ?? false;
    } finally {
      f.closeSync();
    }
  }
}

enum LayoutProblem {
  /// The image ends before its files do.
  cut,

  /// Holds a file over 4 GB that cannot be split.
  large,
}

class LayoutError implements Exception {
  const LayoutError(this.problem);
  final LayoutProblem problem;
  @override
  String toString() => 'LayoutError: ${problem.name}';
}

enum _From { zeros, image, own }

class _Piece {
  _Piece(this.from, this.at, this.length);
  final _From from;
  final int at, length;
}

/// A file or folder on its way from the disc to the drive.
class _Node {
  _Node(this.name, {this.files, this.pieces = const [], required this.time});
  final String name;
  final DateTime time;

  /// What a folder holds; null for a file.
  final List<_Node>? files;

  /// Where the contents of a file are.
  List<_Piece> pieces;

  /// Bytes that are not in the image, for pieces from [_From.own].
  Uint8List own = Uint8List(0);

  int get size => pieces.fold(0, (n, x) => n + x.length);

  _Node? find(String path) {
    _Node? at = this;
    for (final name in path.split('/')) {
      at = at?.files?.where((f) => f.name.toLowerCase() == name).firstOrNull;
    }
    return at;
  }
}

Uint8List _read(RandomAccessFile f, int at, int n) {
  f.setPositionSync(at);
  final b = f.readSync(n);
  if (b.length < n) throw const LayoutError(LayoutProblem.cut);
  return b;
}

/// Reads UDF, the format of DVDs, in the plain form that Microsoft's images and
/// most others have.
class _Udf {
  _Udf(this.f, this.start, this.length);
  static const block = 2048;
  final RandomAccessFile f;

  /// Where the partition starts, in bytes, and how long the image is.
  final int start, length;
  String label = '';
  late final _Node root;

  bool get windows => root.find('sources/boot.wim') != null && starts;

  /// UEFI computers look for one of these, by the kind of their processor.
  bool get starts => root.find('efi/boot')?.files?.any((x) => RegExp(r'^boot(x64|ia32|aa64)\.efi$', caseSensitive: false).hasMatch(x.name)) ?? false;

  static int _tag(ByteData b) => b.lengthInBytes < 16 ? 0 : b.getUint16(0, Endian.little);

  static _Udf? open(RandomAccessFile f) {
    final length = f.lengthSync();
    ByteData at(int n) => ByteData.sublistView((n + 1) * block > length ? Uint8List(0) : _read(f, n * block, block));
    final anchor = at(256);
    if (_tag(anchor) != 2) return null;
    final from = anchor.getUint32(20, Endian.little), count = min(anchor.getUint32(16, Endian.little) ~/ block, 64);
    int? start;
    ByteData? volume;
    for (var i = 0; i < count; i++) {
      final b = at(from + i);
      final tag = _tag(b);
      if (tag == 8 || tag == 0) break;
      if (tag == 5) start = b.getUint32(188, Endian.little) * block;
      if (tag == 6) volume = b;
    }
    // One plain partition; newer forms put a table in between.
    if (start == null || volume == null || volume.getUint32(212, Endian.little) != block) return null;
    if (volume.getUint32(268, Endian.little) != 1 || volume.getUint8(440) != 1) return null;
    final u = _Udf(f, start, length);
    final name = Uint8List.sublistView(volume, 84, 84 + 128);
    u.label = _text(Uint8List.sublistView(name, 0, min(127, name[127])));
    final set = u._block(volume.getUint32(252, Endian.little));
    if (_tag(set) != 256) return null;
    u.root = u._node('', set.getUint32(404, Endian.little), 0);
    return u;
  }

  ByteData _block(int n) {
    final at = start + n * block;
    if (at + block > length) throw const LayoutError(LayoutProblem.cut);
    return ByteData.sublistView(_read(f, at, block));
  }

  /// The first byte says whether a letter takes one byte or two.
  static String _text(Uint8List b) {
    if (b.isEmpty) return '';
    if (b[0] != 16) return String.fromCharCodes(b, 1);
    return String.fromCharCodes([for (var i = 1; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1]]);
  }

  static DateTime _time(ByteData b, int at) =>
      DateTime(b.getInt16(at + 2, Endian.little), b.getUint8(at + 4), b.getUint8(at + 5), b.getUint8(at + 6), b.getUint8(at + 7), b.getUint8(at + 8));

  _Node _node(String name, int icb, int depth) {
    if (depth > 60) throw const FormatException('Folders without end');
    final b = _block(icb);
    final wide = _tag(b) == 266;
    if (!wide && _tag(b) != 261) throw const FormatException('Damaged file table');
    final time = _time(b, wide ? 92 : 84);
    final pieces = _pieces(b, start + icb * block, wide ? 208 : 168);
    if (b.getUint8(27) != 4) return _Node(name, pieces: pieces, time: time);
    final all = BytesBuilder();
    for (final x in pieces) {
      all.add(_read(f, x.at, x.length));
    }
    final list = all.takeBytes();
    final d = ByteData.sublistView(list);
    final files = <_Node>[];
    for (var at = 0; at + 38 <= list.length;) {
      if (d.getUint16(at, Endian.little) != 257) break;
      final flags = d.getUint8(at + 18), n = d.getUint8(at + 19), skip = d.getUint16(at + 36, Endian.little);
      // Neither deleted nor the way back up.
      if (flags & 0x0C == 0) {
        files.add(_node(_text(Uint8List.sublistView(list, at + 38 + skip, at + 38 + skip + n)), d.getUint32(at + 24, Endian.little), depth + 1));
      }
      at += (38 + skip + n + 3) & ~3;
    }
    return _Node(name, files: files, time: time);
  }

  /// Where the contents of a file entry are. [at]: where that entry itself is.
  /// [sizes]: position of the two sizes in front of the list.
  List<_Piece> _pieces(ByteData b, int at, int sizes) {
    var left = b.getUint64(56, Endian.little);
    var i = sizes + 8 + b.getUint32(sizes, Endian.little);
    var end = i + b.getUint32(sizes + 4, Endian.little);
    final kind = b.getUint16(34, Endian.little) & 7;
    // Small files can lie in the entry itself.
    if (kind == 3) return [if (left > 0) _Piece(_From.image, at + i, left)];
    if (kind > 1) throw const FormatException('Unknown file table');
    final out = <_Piece>[];
    final step = kind == 0 ? 8 : 16;
    while (left > 0 && i + step <= end) {
      final n = b.getUint32(i, Endian.little), where = start + b.getUint32(i + 4, Endian.little) * block;
      final size = min(n & 0x3FFFFFFF, left);
      if (size == 0) break;
      if (n >> 30 == 3) {
        // The list goes on in another block.
        b = _block((where - start) ~/ block);
        i = 24;
        end = 24 + b.getUint32(20, Endian.little);
        continue;
      }
      if (n >> 30 == 0) {
        if (where + size > length) throw const LayoutError(LayoutProblem.cut);
        out.add(_Piece(_From.image, where, size));
      } else {
        out.add(_Piece(_From.zeros, 0, size));
      }
      left -= size;
      i += step;
    }
    if (left > 0) throw const LayoutError(LayoutProblem.cut);
    return out;
  }
}

/// The part of [pieces] that holds [length] bytes from [at] on.
List<_Piece> _slice(List<_Piece> pieces, int at, int length) {
  final out = <_Piece>[];
  for (final x in pieces) {
    if (length <= 0) break;
    if (at >= x.length) {
      at -= x.length;
      continue;
    }
    final n = min(x.length - at, length);
    out.add(_Piece(x.from, x.from == _From.zeros ? 0 : x.at + at, n));
    at = 0;
    length -= n;
  }
  if (length > 0) throw const LayoutError(LayoutProblem.cut);
  return out;
}

/// Replaces files that FAT32 cannot hold.
void _splitLarge(RandomAccessFile f, _Node folder, int limit, int part) {
  final files = folder.files!;
  for (final x in [...files]) {
    if (x.files != null) {
      _splitLarge(f, x, limit, part);
    } else if (x.size > limit) {
      if (p.extension(x.name).toLowerCase() != '.wim') throw const LayoutError(LayoutProblem.large);
      final base = p.basenameWithoutExtension(x.name);
      final i = files.indexOf(x);
      files.replaceRange(i, i + 1, _splitWim(f, x, base, part));
    }
  }
}

/// Splits a Windows image file into parts, as "Dism /Split-Image" does.
///
/// It is made of a header, many separately packed pieces, a table that says
/// where each of them is, and a description in XML. A part is the same with
/// some of the pieces. Those that describe folders all go in the first part.
List<_Node> _splitWim(RandomAccessFile f, _Node wim, String base, int limit) {
  Uint8List read(int at, int n) {
    final b = BytesBuilder(copy: false);
    for (final x in _slice(wim.pieces, at, n)) {
      b.add(_read(f, x.at, x.length));
    }
    return b.takeBytes();
  }

  // Seven bytes of size and one of flags, then where it is.
  int size(ByteData d, int at) => d.getUint64(at, Endian.little) & 0x00FFFFFFFFFFFFFF;
  const metadata = 2, packed = 4, solid = 16;
  final head = read(0, 208);
  final h = ByteData.sublistView(head);
  final table = size(h, 48), xml = size(h, 72);
  if (String.fromCharCodes(head, 0, 5) != 'MSWIM' ||
      h.getUint32(12, Endian.little) != 0x10D00 ||
      h.getUint16(42, Endian.little) != 1 ||
      table % 50 != 0 ||
      (head[55] | head[79]) & packed != 0) {
    throw const LayoutError(LayoutProblem.large);
  }
  final list = read(h.getUint64(56, Endian.little), table);
  final about = _slice(wim.pieces, h.getUint64(80, Endian.little), xml);
  final entries = [for (var i = 0; i < table; i += 50) ByteData.sublistView(list, i, i + 50)];
  // In the order in which they lie there, so that they are read in one go.
  entries.sort((a, b) {
    final m = (b.getUint8(7) & metadata) - (a.getUint8(7) & metadata);
    return m != 0 ? m : a.getUint64(8, Endian.little).compareTo(b.getUint64(8, Endian.little));
  });
  final parts = <List<ByteData>>[[]];
  var full = 208 + xml;
  for (final e in entries) {
    if (e.getUint8(7) & solid != 0) throw const LayoutError(LayoutProblem.large);
    final n = size(e, 0) + 50;
    if (208 + xml + n > limit) throw const LayoutError(LayoutProblem.large);
    if (full + n > limit) {
      // Setup expects all descriptions of folders in the first one.
      if (e.getUint8(7) & metadata != 0) throw const LayoutError(LayoutProblem.large);
      parts.add([]);
      full = 208 + xml;
    }
    parts.last.add(e);
    full += n;
  }

  final out = <_Node>[];
  for (final (i, part) in parts.indexed) {
    final pieces = <_Piece>[_Piece(_From.own, 0, 208)];
    final own = BytesBuilder();
    final mine = Uint8List.fromList(head);
    final m = ByteData.sublistView(mine);
    final rows = BytesBuilder();
    var at = 208;
    for (final e in part) {
      final row = Uint8List.fromList(Uint8List.sublistView(e));
      final n = size(e, 0);
      pieces.addAll(_slice(wim.pieces, e.getUint64(8, Endian.little), n));
      ByteData.sublistView(row)
        ..setUint64(8, at, Endian.little)
        ..setUint16(24, i + 1, Endian.little);
      rows.add(row);
      at += n;
    }
    void entry(int where, int n, int flags) {
      m.setUint64(where, n, Endian.little);
      m.setUint8(where + 7, flags);
      m.setUint64(where + 8, n == 0 ? 0 : at, Endian.little);
      m.setUint64(where + 16, n, Endian.little);
      at += n;
    }

    // "This is one part of several".
    m.setUint32(16, h.getUint32(16, Endian.little) | 8, Endian.little);
    m.setUint16(40, i + 1, Endian.little);
    m.setUint16(42, parts.length, Endian.little);
    entry(48, rows.length, head[55]);
    pieces.add(_Piece(_From.own, 208, rows.length));
    entry(72, xml, head[79]);
    pieces.addAll(about);
    // Installation images do not start by themselves, and the checksums of the
    // whole file, which are optional, hold for none of the parts.
    entry(96, 0, 0);
    m.setUint32(120, 0, Endian.little);
    entry(124, 0, 0);
    own
      ..add(mine)
      ..add(rows.takeBytes());
    out.add(_Node('$base${i == 0 ? '' : i + 1}.swm', pieces: pieces, time: wim.time)..own = own.takeBytes());
  }
  return out;
}

/// Lays files out on a drive with one FAT32 partition.
class _Fat {
  _Fat(this.disc, this.drive);
  final _Udf disc;
  final int? drive;

  static const sector = 512;

  /// Where the partition starts, in sectors: at 1 MB, as Windows does it.
  static const first = 2048;

  final _out = <_Piece>[];
  final _own = BytesBuilder();
  int _at = 0;

  void _add(_From from, int at, int length) {
    if (length == 0) return;
    _at += length;
    final last = _out.lastOrNull;
    if (last != null && last.from == from && (from == _From.zeros || last.at + last.length == at)) {
      _out.last = _Piece(from, last.at, last.length + length);
    } else {
      _out.add(_Piece(from, at, length));
    }
  }

  void _bytes(Uint8List b) {
    _add(_From.own, _own.length, b.length);
    _own.add(b);
  }

  void _zerosTo(int at) => _add(_From.zeros, 0, at - _at);

  /// Bytes that the names of a folder take. The one at the top holds the name
  /// of the drive, the others two that lead to itself and up.
  int _folder(_Node n) => 32 * n.files!.fold<int>(identical(n, disc.root) ? 1 : 2, (s, f) => s + 1 + (f.name.length + 12) ~/ 13);

  UsbLayout build() {
    final folders = <_Node>[], files = <_Node>[];
    void walk(_Node n) {
      folders.add(n);
      for (final x in n.files!) {
        x.files == null ? files.add(x) : walk(x);
      }
    }

    walk(disc.root);
    int bytes(_Node n) => n.files == null ? n.size : _folder(n);
    int take(int cluster) => [...folders, ...files].fold(0, (s, n) => s + (bytes(n) + cluster - 1) ~/ cluster);

    // The sizes that Windows itself takes, in sectors.
    final want = drive ?? take(4096) * 4096 + 64 * 1024 * 1024;
    final total = min(want ~/ sector - first, 0xFFFFFFFF - first);
    var per = total <= 16 << 20
        ? 8
        : total <= 32 << 20
            ? 16
            : total <= 64 << 20
                ? 32
                : 64;
    late int table, reserved, clusters;
    while (true) {
      table = ((total ~/ per + 2) * 4 + sector - 1) ~/ sector;
      // Has the files start at a whole megabyte, where drives are fastest.
      reserved = 32 + (-(32 + 2 * table)) % 2048;
      clusters = (total - reserved - 2 * table) ~/ per;
      // With fewer than that it would be FAT16.
      if (clusters >= 65525 || per == 1) break;
      per ~/= 2;
    }
    final cluster = per * sector;

    final starts = <_Node, int>{};
    final fat = <int>[0x0FFFFFF8, 0x0FFFFFFF];
    for (final n in [...folders, ...files]) {
      final count = (bytes(n) + cluster - 1) ~/ cluster;
      starts[n] = count == 0 ? 0 : fat.length;
      for (var i = 1; i <= count; i++) {
        fat.add(i == count ? 0x0FFFFFFF : fat.length + 1);
      }
    }

    _bytes(_master(total));
    _zerosTo(first * sector);
    final boot = _boot(total, per, reserved, table), info = _info(clusters - (fat.length - 2), fat.length);
    for (var i = 0; i < 2; i++) {
      _bytes(boot);
      _bytes(info);
      _zerosTo((first + 6 * (i + 1)) * sector);
    }
    _zerosTo((first + reserved) * sector);
    final entries = Uint8List(fat.length * 4);
    final d = ByteData.sublistView(entries);
    for (final (i, x) in fat.indexed) {
      d.setUint32(i * 4, x, Endian.little);
    }
    for (var i = 1; i <= 2; i++) {
      _bytes(entries);
      _zerosTo((first + reserved + i * table) * sector);
    }
    final data = _at;
    int place(_Node n) => data + (starts[n]! - 2) * cluster;
    void contents(_Node up, _Node n) {
      _zerosTo(place(n));
      _bytes(_list(n, up, starts));
    }

    contents(disc.root, disc.root);
    for (final n in folders) {
      for (final x in n.files!) {
        if (x.files != null) _parent[x] = n;
      }
    }
    for (final n in folders.skip(1)) {
      contents(_parent[n]!, n);
    }
    for (final n in files) {
      if (starts[n] == 0) continue;
      _zerosTo(place(n));
      final base = _own.length;
      _own.add(n.own);
      for (final x in n.pieces) {
        _add(x.from, x.from == _From.own ? base + x.at : x.at, x.length);
      }
    }
    // Whole clusters, so a drive of the smallest size has room for all.
    _zerosTo(data + (fat.length - 2) * cluster);
    return UsbLayout._(_out, _own, _at);
  }

  final _parent = <_Node, _Node>{};

  /// The first sector: one partition that fills the drive. Old computers
  /// without UEFI run the code in it, which only tells why nothing happens.
  Uint8List _master(int total) {
    final b = Uint8List(sector), d = ByteData.sublistView(b);
    // xor ax,ax; mov ds,ax; mov si,text; cld
    // next: lodsb; test al,al; jz end; mov ah,0Eh; mov bx,7; int 10h; jmp next
    // end: hlt; jmp end
    b.setAll(0, [0x31, 0xC0, 0x8E, 0xD8, 0xBE, 0x19, 0x7C, 0xFC, 0xAC, 0x84, 0xC0, 0x74, 0x09, 0xB4, 0x0E, 0xBB, 0x07, 0x00, 0xCD, 0x10, 0xEB, 0xF2, 0xF4, 0xEB, 0xFD]);
    b.setAll(25, 'This USB drive starts computers in UEFI mode only.\r\nChoose UEFI in the settings of this computer.\r\n'.codeUnits);
    d.setUint32(440, _serial, Endian.little);
    // Active, FAT32; the old way to count sectors ends where it ends.
    b.setAll(446, [0x80, 0x20, 0x21, 0x00, 0x0C, 0xFE, 0xFF, 0xFF]);
    d.setUint32(454, first, Endian.little);
    d.setUint32(458, total, Endian.little);
    b.setAll(510, [0x55, 0xAA]);
    return b;
  }

  final int _serial = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;

  Uint8List _boot(int total, int per, int reserved, int table) {
    final b = Uint8List(sector), d = ByteData.sublistView(b);
    b.setAll(0, [0xEB, 0x58, 0x90, ...'MSDOS5.0'.codeUnits]);
    d.setUint16(11, sector, Endian.little);
    b[13] = per;
    d.setUint16(14, reserved, Endian.little);
    b[16] = 2;
    b[21] = 0xF8;
    d.setUint16(24, 63, Endian.little);
    d.setUint16(26, 255, Endian.little);
    d.setUint32(28, first, Endian.little);
    d.setUint32(32, total, Endian.little);
    d.setUint32(36, table, Endian.little);
    d.setUint32(44, 2, Endian.little);
    d.setUint16(48, 1, Endian.little);
    d.setUint16(50, 6, Endian.little);
    b[64] = 0x80;
    b[66] = 0x29;
    d.setUint32(67, _serial, Endian.little);
    b.setAll(71, _label);
    b.setAll(82, 'FAT32   '.codeUnits);
    // hlt; jmp back
    b.setAll(90, [0xF4, 0xEB, 0xFD]);
    b.setAll(510, [0x55, 0xAA]);
    return b;
  }

  Uint8List _info(int free, int next) {
    final b = Uint8List(sector), d = ByteData.sublistView(b);
    d.setUint32(0, 0x41615252, Endian.little);
    d.setUint32(484, 0x61417272, Endian.little);
    d.setUint32(488, free, Endian.little);
    d.setUint32(492, next, Endian.little);
    d.setUint32(508, 0xAA550000, Endian.little);
    return b;
  }

  late final List<int> _label = () {
    final s = disc.label.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_-]'), '');
    return (s.isEmpty ? 'USB' : s).padRight(11).substring(0, 11).codeUnits;
  }();

  static final _plain = RegExp(r'^[A-Z0-9_$~!#%&\-{}@^()]{1,8}(\.[A-Z0-9_$~!#%&\-{}@^()]{1,3})?$');

  /// A folder: for each file its long name in pieces of 13 letters, and an
  /// entry with an old name of 8 and 3.
  Uint8List _list(_Node n, _Node up, Map<_Node, int> starts) {
    final b = Uint8List(_folder(n)), d = ByteData.sublistView(b);
    var at = 0;
    void entry(List<int> name, int flags, int start, int size, DateTime time) {
      b.setAll(at, name);
      b[at + 11] = flags;
      final year = time.year.clamp(1980, 2107) - 1980;
      final day = year << 9 | time.month << 5 | time.day, clock = time.hour << 11 | time.minute << 5 | time.second ~/ 2;
      for (final (i, v) in [(14, clock), (16, day), (18, day), (22, clock), (24, day)]) {
        d.setUint16(at + i, v, Endian.little);
      }
      d.setUint16(at + 20, start >> 16, Endian.little);
      d.setUint16(at + 26, start & 0xFFFF, Endian.little);
      d.setUint32(at + 28, size, Endian.little);
      at += 32;
    }

    const folder = 0x10, archive = 0x20;
    if (identical(n, disc.root)) {
      entry(_label, 8, 0, 0, n.time);
    } else {
      entry('.          '.codeUnits, folder, starts[n]!, 0, n.time);
      // The folder at the top counts as 0 there.
      entry('..         '.codeUnits, folder, identical(up, disc.root) ? 0 : starts[up]!, 0, up.time);
    }
    // Old names that are taken; those that need no change come first.
    final taken = {for (final x in n.files!) if (_plain.hasMatch(x.name.toUpperCase())) x.name.toUpperCase()};
    for (final x in n.files!) {
      final upper = x.name.toUpperCase();
      var old = upper;
      if (!_plain.hasMatch(upper)) {
        String clean(String s, int n) {
          final c = s.replaceAll(RegExp(r'[ .]'), '').replaceAll(RegExp(r'[^A-Z0-9_$~!#%&\-{}@^()]'), '_');
          return c.substring(0, min(n, c.length));
        }

        final dot = upper.lastIndexOf('.');
        final base = clean(dot > 0 ? upper.substring(0, dot) : upper, 8), end = dot > 0 ? clean(upper.substring(dot + 1), 3) : '';
        for (var i = 1;; i++) {
          final tail = '~$i';
          old = base.substring(0, min(base.length, 8 - tail.length)) + tail + (end.isEmpty ? '' : '.$end');
          if (taken.add(old)) break;
        }
      }
      final dot = old.lastIndexOf('.');
      final short = ((dot < 0 ? old : old.substring(0, dot)).padRight(8) + (dot < 0 ? '' : old.substring(dot + 1)).padRight(3)).codeUnits;
      final sum = short.fold(0, (s, c) => ((s >> 1 | s << 7) + c) & 0xFF);
      // The last piece comes first.
      final units = x.name.codeUnits, count = (units.length + 12) ~/ 13;
      for (var i = count - 1; i >= 0; i--) {
        b[at] = i + 1 | (i == count - 1 ? 0x40 : 0);
        b[at + 11] = 0x0F;
        b[at + 13] = sum;
        for (final (j, where) in const [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30].indexed) {
          final k = i * 13 + j;
          d.setUint16(at + where, k < units.length ? units[k] : k == units.length ? 0 : 0xFFFF, Endian.little);
        }
        at += 32;
      }
      entry(short, x.files == null ? archive : folder, starts[x]!, x.files == null ? x.size : 0, x.time);
    }
    return b;
  }
}
