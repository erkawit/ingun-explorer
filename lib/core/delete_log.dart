import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// One permanent delete that the person confirmed.
class DeleteRecord {
  DeleteRecord(this.id, this.when, this.place, this.paths, this.count, this.bytes);
  final int id, when;

  /// Name of the server or device it was on; empty = this device.
  final String place;

  /// The first [DeleteLog.maxPaths] of the [count] items that were chosen.
  final List<String> paths;
  final int count;

  /// Null when the size was not known at the time.
  final int? bytes;

  /// False until the outcome is known, for example after a crash.
  bool finished = false;
  String? error;
}

/// Every confirmed permanent delete, one JSON line each, in the app's own
/// folder. Nothing sends it anywhere.
class DeleteLog {
  DeleteLog(String dir) : file = File(p.join(dir, 'deletions.jsonl'));
  final File file;
  static const maxPaths = 200;
  static const _maxBytes = 4 * 1024 * 1024;

  /// Written before anything is deleted, so an interrupted delete is on record too.
  Future<int> confirmed(List<String> paths, {String place = '', int? bytes}) async {
    final now = DateTime.now();
    final id = now.microsecondsSinceEpoch;
    await _trim();
    await _add({
      'id': id,
      'when': now.millisecondsSinceEpoch,
      if (place.isNotEmpty) 'place': place,
      'count': paths.length,
      'bytes': ?bytes,
      'paths': paths.take(maxPaths).toList(),
    });
    return id;
  }

  Future<void> finished(int id, String? error) => _add({'id': id, 'done': error == null, 'error': ?error});

  Future<void> _add(Map<String, Object?> line) =>
      file.writeAsString('${jsonEncode(line)}\n', mode: FileMode.append, flush: true);

  /// Newest first.
  Future<List<DeleteRecord>> read() async {
    if (!await file.exists()) return [];
    final out = <int, DeleteRecord>{};
    for (final l in const LineSplitter().convert(utf8.decode(await file.readAsBytes(), allowMalformed: true))) {
      try {
        final j = jsonDecode(l) as Map<String, dynamic>;
        final id = j['id'] as int;
        if (j.containsKey('done')) {
          out[id]
            ?..finished = true
            ..error = j['error'] as String?;
        } else {
          out[id] = DeleteRecord(id, j['when'] as int, j['place'] as String? ?? '', (j['paths'] as List).cast<String>(), j['count'] as int, j['bytes'] as int?);
        }
      } catch (_) {
        // A line cut short by a crash or a full disk.
      }
    }
    return out.values.toList().reversed.toList();
  }

  /// Drops the oldest half once the file is large.
  Future<void> _trim() async {
    if (!await file.exists() || await file.length() < _maxBytes) return;
    final lines = const LineSplitter().convert(utf8.decode(await file.readAsBytes(), allowMalformed: true));
    final t = File('${file.path}.tmp');
    await t.writeAsString('${lines.skip(lines.length ~/ 2).join('\n')}\n', flush: true);
    await t.rename(file.path);
  }
}
