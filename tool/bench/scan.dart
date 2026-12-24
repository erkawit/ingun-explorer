import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../../lib/core/index/crew.dart';
import '../../lib/core/index/names.dart';

Future<void> main(List<String> a) async {
  final size = int.parse(a[0]), batch = int.parse(a[1]);
  for (final round in ['cold', 'warm', 'warm']) {
    final crew = Crew(size), names = NameIndex()..add('C:\\', -1, true);
    final queue = Queue<Folder>.of([(0, 'C:\\')]);
    final busy = <Future<void>>{};
    final t = Stopwatch()..start(), main = Stopwatch();
    var folders = 0, told = 0;
    names.beginScan();
    void take(Uint8List b, Map<int, String> paths) {
      main.start();
      final r = ListingReader(b);
      while (r.more) {
        final (dir, n) = r.folder();
        folders++;
        if (n < 0) continue;
        final path = paths[dir]!;
        names.merge(dir, r, n, (row, isNew) => queue.add((row, path.endsWith('\\') ? '$path${names.name(row)}' : '$path\\${names.name(row)}')), null);
      }
      main.stop();
    }
    while ((queue.isNotEmpty || busy.isNotEmpty) && t.elapsed.inSeconds < 400) {
      while (queue.isNotEmpty && busy.length < size + 2) {
        final n = min(queue.length, queue.length < 200 ? 4 : batch);
        final load = [for (var i = 0; i < n; i++) queue.removeFirst()];
        final paths = {for (final (row, path) in load) row: path};
        late final Future<void> f;
        f = crew.read(load).then((b) { busy.remove(f); take(b, paths); });
        busy.add(f);
      }
      await Future.any(busy);
      if (t.elapsed.inSeconds >= told + 20) { told = t.elapsed.inSeconds; print('  $told s: ${names.count} names, $folders folders, waiting ${queue.length}'); }
    }
    print('$round readers=$size batch=$batch: ${names.count} names, $folders folders, ${t.elapsedMilliseconds} ms, main ${main.elapsedMilliseconds} ms');
  }
  exit(0);
}
