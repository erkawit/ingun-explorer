import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:path/path.dart' as p;

import 'drives.dart';
import 'system.dart';

typedef Report = void Function(String phase, double part);

/// Discs, and images over a whole USB drive or memory card.
class LinuxBurn {
  /// Counts image files that are attached as a drive (loop devices) as USB
  /// drives, which they stand in for in the tests.
  static bool images = false;

  /// xorriso writes the discs. Our packages ask for it.
  static bool get discs => Linux.which('xorriso') != null;

  static bool _stop = false;
  static Process? _writing;
  static void cancel() {
    _stop = true;
    _writing?.kill();
  }

  static Map<String, Object> answer(String r) {
    final known = const {'ok', 'busy', 'cancelled', 'different'}.contains(r);
    return {'state': known ? r : 'failed', 'why': known ? '' : r};
  }

  // ---- USB drives and memory cards

  static Future<List<Map<String, Object?>>> targets() async {
    final u = await UDisks.look();
    if (u == null) return const [];
    final out = <Map<String, Object?>>[];
    final ours = systemDisks();
    for (final b in u.blocks) {
      if (b.partition || b.size == 0 || b.readOnly) continue;
      final d = u.drive(b);
      if (b.loop) {
        if (!images) continue;
      } else {
        final bus = d['ConnectionBus']?.asString() ?? '';
        // Tablets keep their system on a soldered card, which cannot be removed.
        final card = bus == 'sdio' && (d['MediaRemovable']?.asBoolean() ?? false);
        if (b.drive.value == '/' || !_isWhole(b) || b.ignored || bus != 'usb' && !card || (d['Optical']?.asBoolean() ?? false)) continue;
        if ((d['MediaCompatibility']?.asStringArray() ?? const <String>[]).any((m) => m.startsWith('optical'))) continue;
      }
      final all = u.with_(b);
      final open = [for (final x in all) ...x.mounts];
      // Never the drive this system started from, even when that is a USB one.
      if (ours.contains(p.basename(b.device)) || open.any((m) => m == '/' || !Mount(m, '', b.device).shown)) continue;
      final name = u.driveName(b);
      out.add({
        'device': b.device,
        // Another drive that gets the same name has another one of these.
        'id': '$name|${b.size}|${d['Serial']?.asString() ?? ''}|${d['WWN']?.asString() ?? ''}',
        'name': name,
        'size': b.size,
        'paths': open,
        'volumes': [for (final x in all) if (x.label.isNotEmpty) x.label],
        'object': b.path,
      });
    }
    return out;
  }

  /// The disks under the system's own folders, through LVM and encryption.
  static Set<String> systemDisks() {
    final out = <String>{};
    void add(String name) {
      final at = Directory('/sys/class/block/$name');
      if (!at.existsSync() || !out.add(name)) return;
      final real = at.resolveSymbolicLinksSync();
      if (File('$real/partition').existsSync()) add(p.basename(p.dirname(real)));
      final below = Directory('$real/slaves');
      if (below.existsSync()) below.listSync(followLinks: false).forEach((e) => add(p.basename(e.path)));
    }

    for (final m in Mount.all()) {
      if (!m.source.startsWith('/dev/') || m.path != '/' && m.shown) continue;
      try {
        final name = p.basename(File(m.source).resolveSymbolicLinksSync());
        // Snaps and other images attached by the system say nothing.
        if (!name.startsWith('loop')) add(name);
      } on FileSystemException {
        // Such as /dev/root.
      }
    }
    return out;
  }

  static bool _isWhole(Block b) => !File('/sys/class/block/${p.basename(b.device)}/partition').existsSync() && !b.device.startsWith('/dev/dm-') && !b.device.startsWith('/dev/mapper/');

  static Future<String> writeImage(String path, String layout, String device, String id, {required bool check, required Report report}) async {
    const gone = 'The drive is not there any more.';
    _stop = false;
    Future<Map<String, Object?>?> same() async => (await targets()).where((t) => t['device'] == device && t['id'] == id).firstOrNull;
    final t = await same();
    if (t == null) return gone;
    ImageSource? source;
    RandomAccessFile? to;
    try {
      source = await ImageSource.open(path, layout);
      report('prepare', 0);
      final size = t['size']! as int;
      if (source.size <= 0) return 'The image is empty.';
      if (source.size > size) return 'There is not enough space on the drive.';
      // The list of partitions and the file system count in sectors of 512 bytes.
      if (layout.isNotEmpty && _sector(device) != 512) return 'This drive has an unusual sector size.';
      // The image itself must not be on it.
      final image = await File(path).resolveSymbolicLinks();
      if ((t['paths']! as List<String>).any((m) => p.isWithin(m, image))) return gone;
      final u = await UDisks.look();
      final b = u?.blocks.where((x) => x.path == t['object']).firstOrNull;
      if (b == null) return gone;
      for (final x in u!.with_(b)) {
        for (var i = 0; i < x.mounts.length; i++) {
          try {
            await UDisks.ask(x.path, 'Filesystem', 'Unmount');
          } on DBusMethodResponseException {
            return 'busy';
          }
        }
        if (x.encrypted) await UDisks.ask(x.path, 'Encrypted', 'Lock').then((_) {}, onError: (Object _) {});
      }
      to = await _openDevice(b.path);
      // The password can take a while, and sticks can be swapped meanwhile.
      if (await same() == null) return gone;
      if (_stop) return 'cancelled';
      final r = await copy(source, to, check: check, report: report, forget: () => _forget(device));
      await to.close();
      to = null;
      if (r == 'ok') {
        // Has the system read the new list of partitions.
        await UDisks.ask(b.path, 'Block', 'Rescan').then((_) {}, onError: (Object _) {});
      }
      return r;
    } on DBusMethodResponseException catch (e) {
      final name = e.response.errorName;
      if (name.endsWith('.NotAuthorizedDismissed')) return 'cancelled';
      final why = LinuxDrives.errorText(e);
      return why.contains('busy') ? 'busy' : why;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    } on FormatException {
      return 'The list of files could not be read.';
    } finally {
      await to?.close();
      await source?.close();
    }
  }

  static int _sector(String device) {
    try {
      return int.parse(File('/sys/class/block/${p.basename(device)}/queue/logical_block_size').readAsStringSync().trim());
    } catch (_) {
      return 512;
    }
  }

  /// The system asks for the password of an administrator and hands over the
  /// open drive; the app itself never runs as one.
  static Future<RandomAccessFile> _openDevice(DBusObjectPath block) async {
    const exclusive = 0x80, closeOnExec = 0x80000;
    final r = await Linux.system.callMethod(
        destination: UDisks.name,
        path: block,
        interface: '${UDisks.name}.Block',
        name: 'OpenDevice',
        values: [const DBusString('rw'), DBusDict.stringVariant({'flags': const DBusInt32(exclusive | closeOnExec)})],
        allowInteractiveAuthorization: true);
    return r.returnValues.first.asUnixFd().toFile();
  }

  /// Has the next reads come from the drive itself, not from memory.
  static void _forget(String device) {
    const dontNeed = 4;
    final advise = DynamicLibrary.process().lookupFunction<Int32 Function(Int32, Int64, Int64, Int32), int Function(int, int, int, int)>('posix_fadvise');
    for (final f in Directory('/proc/self/fd').listSync(followLinks: false).whereType<Link>()) {
      try {
        if (f.targetSync() == device) advise(int.parse(p.basename(f.path)), 0, 0, dontNeed);
      } on FileSystemException {
        // Closed meanwhile.
      }
    }
  }

  static Future<String> copy(ImageSource from, RandomAccessFile to, {required bool check, required Report report, void Function()? forget}) async {
    const chunk = 4 << 20;
    final a = Uint8List(chunk), b = Uint8List(chunk);
    final length = from.size, head = length < chunk ? length : chunk;
    // The start holds the list of partitions. It is cleared first and written
    // last, so a drive that was cut short is plainly empty.
    await to.setPosition(0);
    await to.writeFrom(a, 0, head);
    for (var at = head, n = 0; at < length; at += n) {
      if (_stop) return 'cancelled';
      report('write', at / length);
      n = length - at < chunk ? length - at : chunk;
      await from.read(a, n, at);
      await to.setPosition(at);
      await to.writeFrom(a, 0, n);
      // Otherwise it all waits in memory, and the last percent takes minutes.
      if (at ~/ (64 << 20) != (at + n) ~/ (64 << 20)) await to.flush();
    }
    await from.read(a, head, 0);
    await to.setPosition(0);
    await to.writeFrom(a, 0, head);
    report('finish', 0);
    await to.flush();
    if (check) {
      forget?.call();
      for (var at = 0, n = 0; at < length; at += n) {
        if (_stop) return 'cancelled';
        report('check', at / length);
        n = length - at < chunk ? length - at : chunk;
        await from.read(a, n, at);
        await to.setPosition(at);
        for (var have = 0; have < n;) {
          final r = await to.readInto(b, have, n);
          if (r <= 0) return 'different';
          have += r;
        }
        for (var i = 0; i < n; i++) {
          if (a[i] != b[i]) return 'different';
        }
      }
    }
    report(check ? 'check' : 'write', 1);
    return 'ok';
  }

  // ---- discs

  static Future<List<Map<String, Object?>>> burners() async {
    final u = await UDisks.look();
    if (u == null) return const [];
    return [
      for (final b in u.blocks)
        if (u.drive(b) case final d when !b.partition && (d['MediaCompatibility']?.asStringArray() ?? const <String>[]).any((m) => RegExp(r'^optical_.*_r(w|e|am)?(_|$)|^optical_dvd_plus|^optical_mrw').hasMatch(m)))
          await _burner(b, d, u.driveName(b))
    ];
  }

  static Future<Map<String, Object?>> _burner(Block b, Map<String, DBusValue> d, String name) async {
    final media = d['Media']?.asString() ?? '';
    final writable = RegExp(r'_r(w|e|am)?(_dl)?$|_rw_|_r_').hasMatch(media);
    final blank = d['OpticalBlank']?.asBoolean() ?? false, erasable = RegExp(r'_(rw|re|ram)(_|$)').hasMatch(media);
    return {
      'id': b.device,
      'name': name,
      'disc': writable && (blank || erasable) ? _discName(media) : '',
      'size': writable && (blank || erasable) ? await _capacity(b.device, media) : 0,
      'blank': blank,
      'erasable': erasable,
    };
  }

  /// "optical_dvd_plus_rw" is a DVD+RW.
  static String _discName(String media) =>
      media.replaceFirst('optical_', '').replaceFirst('_plus_', '+').replaceFirst('_', '-').replaceAll('_', ' ').toUpperCase();

  static Future<int> _capacity(String device, String media) async {
    try {
      final r = await Process.run('xorriso', ['-abort_on', 'NEVER', '-outdev', _drive(device), '-toc'], environment: {'LC_ALL': 'C'});
      // "Media space  : 2295104s"
      final m = RegExp(r'Media space\s*:\s*(\d+)s').firstMatch('${r.stdout}${r.stderr}');
      if (m != null && int.parse(m[1]!) > 0) return int.parse(m[1]!) * 2048;
    } on ProcessException {
      // The usual sizes, then.
    }
    return media.contains('bd') ? 25025314816 : media.contains('dvd') ? 4700372992 : 736966656;
  }

  /// Plain files take the place of a burner in the tests.
  static String _drive(String id) => id.startsWith('/dev/sr') || id.startsWith('/dev/sg') ? id : 'stdio:$id';

  static Future<String> burnFiles(List<String> paths, String name, String on, {required bool erase, required bool check, required Report report}) async {
    final roots = discNames(paths);
    final r = await _xorriso([
      '-outdev', _drive(on), if (erase) ...['-blank', 'as_needed'], //
      // Long names for Linux and Mac, Joliet for Windows. Level 3 allows files over 4 GB.
      '-joliet', 'on', '-compliance', 'iso_9660_level=3:joliet_long_names', '-volid', _label(name), '-padding', '300k',
      for (final MapEntry(:key, :value) in roots.entries) ...['-map', value, '/$key'],
      '-commit',
    ], report);
    if (r != 'ok' || !check) return r;
    report('check', 0);
    for (final MapEntry(:key, :value) in roots.entries) {
      if (_stop) return 'cancelled';
      final c = await Process.run('xorriso', ['-abort_on', 'NEVER', '-indev', _drive(on), '-compare_r', value, '/$key'], environment: {'LC_ALL': 'C.UTF-8'});
      final said = '${c.stdout}${c.stderr}';
      if (said.contains('differs') || said.contains('Cannot') || !said.contains('Both file objects match')) return 'different';
    }
    report('check', 1);
    return 'ok';
  }

  /// Two folders can hold files of the same name.
  static Map<String, String> discNames(List<String> paths) {
    final out = <String, String>{};
    for (final x in paths) {
      final name = p.basename(x);
      var as = name;
      for (var i = 2; out.containsKey(as); i++) {
        as = '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}';
      }
      out[as] = x;
    }
    return out;
  }

  /// The name of a disc has at most 32 bytes.
  static String _label(String name) {
    var s = name;
    while (utf8.encode(s).length > 32) {
      s = s.substring(0, s.length - 1);
    }
    return s.isEmpty ? 'IngUn' : s;
  }

  static Future<String> burnImage(String path, String on, {required bool erase, required bool check, required Report report}) async {
    final r = await _xorriso(['-as', 'cdrecord', '-v', 'dev=${_drive(on)}', if (erase) 'blank=as_needed', path], report);
    if (r != 'ok' || !check) return r;
    ImageSource? a;
    RandomAccessFile? b;
    try {
      a = await ImageSource.open(path, '');
      b = await File(on).open();
      const chunk = 2 << 20;
      final x = Uint8List(chunk), y = Uint8List(chunk);
      for (var at = 0, n = 0; at < a.size; at += n) {
        if (_stop) return 'cancelled';
        report('check', at / a.size);
        n = a.size - at < chunk ? a.size - at : chunk;
        await a.read(x, n, at);
        for (var have = 0; have < n;) {
          final r = await b.readInto(y, have, n);
          if (r <= 0) return 'different';
          have += r;
        }
        for (var i = 0; i < n; i++) {
          if (x[i] != y[i]) return 'different';
        }
      }
      report('check', 1);
      return 'ok';
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    } finally {
      await a?.close();
      await b?.close();
    }
  }

  static Future<String> _xorriso(List<String> args, Report report) async {
    _stop = false;
    report('prepare', 0);
    final z = await Process.start('xorriso', args, environment: {'LC_ALL': 'C.UTF-8'});
    _writing = z;
    final trouble = <String>[];
    void line(String l) {
      final (phase, part) = progressOf(l) ?? (null, null);
      if (phase != null) report(phase, part!);
      if (RegExp(r': (FAILURE|FATAL|SORRY) :').hasMatch(l)) trouble.add(l.replaceFirst(RegExp(r'^.*?: (FAILURE|FATAL|SORRY) : '), '').trim());
    }

    // It writes over its own lines with carriage returns.
    Future<void> read(Stream<List<int>> s) =>
        s.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen(line).asFuture<void>();
    await Future.wait([read(z.stdout), read(z.stderr)]);
    final code = await z.exitCode;
    _writing = null;
    if (_stop) return 'cancelled';
    if (code == 0) return 'ok';
    if (trouble.any((t) => t.contains('busy'))) return 'busy';
    return trouble.firstOrNull ?? 'xorriso: $code';
  }

  static (String, double)? progressOf(String line) {
    if (line.contains('Blanking')) return ('erase', _percent(line));
    if (line.contains('Closing track') || line.contains('Closing session') || line.contains('fixating')) return ('finish', 0);
    // "xorriso : UPDATE : Writing:     5120s   12.3%   fifo  90%  buf  50%" or
    // "Track 01:   12 of  650 MB written"
    if (line.contains('Writing:') && line.contains('%')) return ('write', _percent(line));
    final m = RegExp(r'(\d+) of\s+(\d+) MB written').firstMatch(line);
    if (m != null && m[2] != '0') return ('write', (int.parse(m[1]!) / int.parse(m[2]!)).clamp(0, 1).toDouble());
    return null;
  }

  static double _percent(String s) => ((double.tryParse(RegExp(r'([\d.]+)%').firstMatch(s)?[1] ?? '') ?? 0) / 100).clamp(0, 1).toDouble();
}

/// What goes on the drive, from its first byte to its last: the image as it is,
/// or pieces of it and of a list; see usb_layout.dart.
class ImageSource {
  ImageSource._(this._image, this._own, this._pieces, this.size);
  final RandomAccessFile _image;
  final RandomAccessFile? _own;
  final List<(int at, int length, int from, int kind)> _pieces;
  final int size;

  /// Throws a [FormatException] when the list makes no sense.
  static Future<ImageSource> open(String path, String layout) async {
    final image = await File(path).open();
    RandomAccessFile? own;
    try {
      final end = await image.length();
      if (layout.isEmpty) return ImageSource._(image, null, [(0, end, 0, 1)], end);
      own = await File(layout).open();
      final last = await own.length();
      final head = await own.read(24);
      if (head.length < 24 || String.fromCharCodes(head.take(8)) != 'INGUNMAP') throw const FormatException();
      final h = ByteData.sublistView(head), count = h.getUint64(8, Endian.little);
      if (count < 1 || count > 10000000) throw const FormatException();
      final list = await own.read(count * 24);
      if (list.length < count * 24) throw const FormatException();
      final l = ByteData.sublistView(list), pieces = <(int, int, int, int)>[];
      var size = 0;
      for (var i = 0; i < count * 24; i += 24) {
        final n = l.getInt64(i, Endian.little), from = l.getInt64(i + 8, Endian.little), kind = l.getInt64(i + 16, Endian.little);
        final limit = kind == 1 ? end : last;
        if (kind < 0 || kind > 2 || n <= 0 || kind != 0 && (from < 0 || from > limit || n > limit - from)) throw const FormatException();
        pieces.add((size, n, from, kind));
        size += n;
      }
      if (size != h.getUint64(16, Endian.little)) throw const FormatException();
      return ImageSource._(image, own, pieces, size);
    } catch (_) {
      await image.close();
      await own?.close();
      rethrow;
    }
  }

  Future<void> read(Uint8List to, int want, int at) async {
    // The last piece that starts at or before `at`.
    var low = 0, high = _pieces.length - 1;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (_pieces[mid].$1 <= at) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    for (var done = 0; done < want; low++) {
      final (start, length, from, kind) = _pieces[low];
      final into = at + done - start, n = want - done < length - into ? want - done : length - into;
      if (kind == 0) {
        to.fillRange(done, done + n, 0);
      } else {
        final f = kind == 1 ? _image : _own!;
        await f.setPosition(from + into);
        for (var have = 0; have < n;) {
          final r = await f.readInto(to, done + have, done + n);
          if (r <= 0) throw const FileSystemException('The image ended early');
          have += r;
        }
      }
      done += n;
    }
  }

  Future<void> close() async {
    await _image.close();
    await _own?.close();
  }
}
