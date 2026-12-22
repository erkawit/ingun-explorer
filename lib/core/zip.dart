import 'dart:io';
import 'dart:typed_data';

/// Reads single files out of a ZIP archive held in memory, which is what
/// office documents are.
class Zip {
  Zip(this.bytes) {
    final d = ByteData.sublistView(bytes);
    var end = -1;
    for (var i = bytes.length - 22; i >= 0 && i > bytes.length - 70000; i--) {
      if (d.getUint32(i, Endian.little) == 0x06054b50) {
        end = i;
        break;
      }
    }
    if (end < 0) throw const FormatException('Not a ZIP archive');
    var at = d.getUint32(end + 16, Endian.little);
    for (var n = d.getUint16(end + 10, Endian.little); n > 0; n--) {
      if (at + 46 > bytes.length || d.getUint32(at, Endian.little) != 0x02014b50) throw const FormatException('Damaged archive');
      final name = d.getUint16(at + 28, Endian.little);
      _files[String.fromCharCodes(bytes, at + 46, at + 46 + name)] =
          (d.getUint32(at + 42, Endian.little), d.getUint32(at + 20, Endian.little), d.getUint16(at + 10, Endian.little));
      at += 46 + name + d.getUint16(at + 30, Endian.little) + d.getUint16(at + 32, Endian.little);
    }
  }

  final Uint8List bytes;
  final _files = <String, (int, int, int)>{};

  /// A small archive can unpack to any size, so one document gets this much.
  static const _most = 100 << 20;
  int _unpacked = 0;

  /// A picture used on every page is unpacked once.
  final _done = <String, Uint8List>{};

  Iterable<String> get names => _files.keys;

  /// One file, or null if there is none. Fails if it is larger than [most].
  Uint8List? read(String name, {int most = 32 << 20}) {
    final old = _done[name];
    if (old != null) return old;
    final f = _files[name];
    if (f == null) return null;
    final (at, size, method) = f;
    final d = ByteData.sublistView(bytes);
    final start = at + 30 + d.getUint16(at + 26, Endian.little) + d.getUint16(at + 28, Endian.little);
    final data = Uint8List.sublistView(bytes, start, start + size);
    if (method == 0) return size > most ? throw const FormatException('Too large') : data;
    if (method != 8) throw const FormatException('Unknown compression');
    final out = BytesBuilder(copy: false);
    final f2 = RawZLibFilter.inflateFilter(raw: true)..process(data, 0, data.length);
    while (true) {
      final piece = f2.processed();
      if (piece == null) break;
      out.add(piece);
      _unpacked += piece.length;
      if (out.length > most || _unpacked > _most) throw const FormatException('Too large');
    }
    return _done[name] = out.takeBytes();
  }
}
