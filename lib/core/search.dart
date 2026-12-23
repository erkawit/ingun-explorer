import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'natural.dart';

/// File name index held as flat byte arrays: about 30-50 bytes per file.
class NameIndex {
  Uint8List _names = Uint8List(1 << 20);
  Uint32List _start = Uint32List(1 << 15);
  Int32List _parent = Int32List(1 << 15);
  int _len = 0;
  int count = 0;

  /// Parent is the row of the containing folder, or -1 for a root.
  /// Folders carry their flag in the first name byte.
  int add(String name, int parent, bool isDir) {
    final b = utf8.encode(name);
    if (count + 1 >= _start.length) {
      _start = Uint32List(_start.length * 2)..setRange(0, count, _start);
      _parent = Int32List(_parent.length * 2)..setRange(0, count, _parent);
    }
    if (_len + b.length + 1 > _names.length) {
      _names = Uint8List(_names.length * 2 + b.length)..setRange(0, _len, _names);
    }
    _start[count] = _len;
    _parent[count] = parent;
    _names[_len++] = isDir ? 1 : 0;
    _names.setRange(_len, _len + b.length, b);
    _len += b.length;
    return count++;
  }

  int _end(int i) => i + 1 < count ? _start[i + 1] : _len;
  String name(int i) => utf8.decode(Uint8List.sublistView(_names, _start[i] + 1, _end(i)), allowMalformed: true);
  bool isDir(int i) => _names[_start[i]] == 1;

  String path(int i) {
    final parts = <String>[];
    for (var k = i; k >= 0; k = _parent[k]) {
      parts.add(name(k));
    }
    return p.joinAll(parts.reversed);
  }

  int _child(int parent, String n) {
    final want = utf8.encode(n);
    outer:
    for (var i = 0; i < count; i++) {
      if (_parent[i] != parent || !isDir(i)) continue;
      final s = _start[i] + 1;
      if (_end(i) - s != want.length) continue;
      for (var k = 0; k < want.length; k++) {
        if (_names[s + k] != want[k]) continue outer;
      }
      return i;
    }
    return -1;
  }

  /// Rows of folders looked up before. Rows never move, so these stay true.
  final _rows = <String, int>{};

  /// Row of a folder, or -1 when it is not indexed.
  int find(String path) {
    final known = _rows[path];
    if (known != null) return known;
    var row = -1;
    for (var r = 0; r < count; r++) {
      if (_parent[r] == -1 && name(r) == path) row = r;
    }
    final up = p.dirname(path);
    if (row < 0 && up != path) {
      final at = find(up);
      if (at >= 0) row = _child(at, p.basename(path));
    }
    if (row >= 0) _rows[path] = row;
    return row;
  }

  /// Adds names that appeared since the scan. Many at once cost hardly more
  /// than one: the list is gone through once.
  void insertAll(Map<String, bool> paths) {
    if (_rows.length > 5000) _rows.clear();
    // A new folder comes before what is in it.
    final sorted = paths.keys.toList()..sort((a, b) => a.length - b.length);
    final under = <int, Set<String>>{};
    for (final dir in {for (final path in sorted) p.dirname(path)}) {
      final at = find(dir);
      if (at >= 0) under[at] = {};
    }
    for (var i = 0; i < count; i++) {
      under[_parent[i]]?.add(name(i));
    }
    for (final path in sorted) {
      // Folders that are new themselves were added a moment ago.
      final at = _rows[p.dirname(path)], n = p.basename(path);
      if (at == null || !(under[at] ??= {}).add(n)) continue;
      final row = add(n, at, paths[path]!);
      if (paths[path]!) _rows[path] = row;
    }
  }

  /// Rows whose name holds every word of [query]; `*` and `?` work as
  /// wildcards. ASCII ignores case, other scripts match exactly or in
  /// lower/upper form.
  List<int> search(String query, {int under = -1, int limit = 500}) {
    final terms = query.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (terms.isEmpty) return const [];
    final plain = <List<Uint8List>>[], globs = <RegExp>[];
    for (final t in terms) {
      if (t.contains('*') || t.contains('?')) {
        globs.add(RegExp('^${RegExp.escape(t).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$', caseSensitive: false, unicode: true));
      } else {
        plain.add({t.toLowerCase(), t, t.toUpperCase()}.map((v) => _fold(utf8.encode(v))).toList());
      }
    }
    final starts = <int>[], rest = <int>[];
    for (var i = 0; i < count; i++) {
      final s = _start[i] + 1, e = _end(i);
      var ok = true, first = false;
      for (final alts in plain) {
        var at = -1;
        for (final n in alts) {
          at = _indexOf(n, s, e);
          if (at >= 0) break;
        }
        if (at < 0) {
          ok = false;
          break;
        }
        if (at == s) first = true;
      }
      if (!ok || _parent[i] < 0) continue;
      if (globs.isNotEmpty) {
        final n = name(i);
        if (!globs.every((g) => g.hasMatch(n))) continue;
      }
      if (under >= 0) {
        var k = _parent[i];
        while (k >= 0 && k != under) {
          k = _parent[k];
        }
        if (k != under) continue;
      }
      (first ? starts : rest).add(i);
      if (starts.length >= limit) break;
    }
    // Names that begin with the words come first, each group in natural order.
    List<int> sorted(List<int> l) {
      final names = {for (final i in l) i: name(i)};
      return l..sort((a, b) => naturalCompare(names[a]!, names[b]!));
    }

    final first = sorted(starts);
    return [...first, ...sorted(rest.take(limit - first.length).toList())];
  }

  static Uint8List _fold(Uint8List b) {
    final o = Uint8List.fromList(b);
    for (var i = 0; i < o.length; i++) {
      if (o[i] >= 65 && o[i] <= 90) o[i] += 32;
    }
    return o;
  }

  int _indexOf(Uint8List n, int s, int e) {
    final names = _names, first = n[0], last = e - n.length;
    for (var i = s; i <= last; i++) {
      var c = names[i];
      if (c >= 65 && c <= 90) c += 32;
      if (c != first) continue;
      var k = 1;
      for (; k < n.length; k++) {
        c = names[i + k];
        if (c >= 65 && c <= 90) c += 32;
        if (c != n[k]) break;
      }
      if (k == n.length) return i;
    }
    return -1;
  }

  void save(String file) {
    final f = File('$file.tmp').openSync(mode: FileMode.write);
    try {
      f.writeFromSync((ByteData(12)
            ..setUint32(0, 0x49475831)
            ..setUint32(4, count)
            ..setUint32(8, _len))
          .buffer
          .asUint8List());
      f.writeFromSync(Uint8List.view(_start.buffer, 0, count * 4));
      f.writeFromSync(Uint8List.view(_parent.buffer, 0, count * 4));
      f.writeFromSync(_names, 0, _len);
    } finally {
      f.closeSync();
    }
    File('$file.tmp').renameSync(file);
  }

  static NameIndex? load(String file) {
    try {
      final b = File(file).readAsBytesSync();
      final h = ByteData.sublistView(b);
      if (h.getUint32(0) != 0x49475831) return null;
      final n = h.getUint32(4), len = h.getUint32(8);
      if (b.length != 12 + n * 8 + len) return null;
      final x = NameIndex()
        ..count = n
        .._len = len
        .._start = Uint32List(n + 1024)
        .._parent = Int32List(n + 1024)
        .._names = Uint8List(len + 65536);
      Uint8List.view(x._start.buffer).setRange(0, n * 4, b, 12);
      Uint8List.view(x._parent.buffer).setRange(0, n * 4, b, 12 + n * 4);
      x._names.setRange(0, len, b, 12 + n * 8);
      return x;
    } catch (_) {
      return null;
    }
  }
}

class Hit {
  const Hit(this.path, this.name, this.isDir, this.size, this.modified);
  final String path, name;
  final bool isDir;
  final int size, modified;
}

/// Talks to the isolate that owns the index, so building it and searching
/// never touch the UI.
class SearchService {
  SendPort? _port;
  Isolate? _iso;
  final _waiting = <int, Completer<List<Hit>>>{};
  int _next = 0;
  int indexed = 0;
  bool ready = false;
  bool building = false;
  void Function()? onChange;

  Future<void> start(List<String> roots, String cacheFile) async {
    final rx = ReceivePort();
    rx.listen((m) {
      switch (m) {
        case SendPort s:
          _port = s;
        case (int id, List<Hit> hits):
          _waiting.remove(id)?.complete(hits);
        case (int n, bool isReady, bool isBuilding):
          indexed = n;
          ready = isReady;
          building = isBuilding;
          onChange?.call();
      }
    });
    _iso = await Isolate.spawn(_main, (rx.sendPort, roots, cacheFile), debugName: 'search');
  }

  Future<List<Hit>> search(String q, {String? under}) {
    final port = _port;
    if (port == null) return Future.value(const []);
    final id = _next++;
    // Only the latest query matters while someone types.
    for (final c in _waiting.values) {
      if (!c.isCompleted) c.complete(const []);
    }
    _waiting.clear();
    final c = _waiting[id] = Completer<List<Hit>>();
    port.send((id, q, under));
    return c.future;
  }

  void added(String path, bool isDir) => _port?.send((path, isDir));
  void rebuild() => _port?.send('rebuild');

  /// Lets go of whole drives, so that they can be unplugged; done once the
  /// system knows.
  Future<void> release(List<String> roots) async {
    final port = _port;
    if (port == null) return;
    final done = ReceivePort();
    port.send((roots, done.sendPort));
    await done.first.timeout(const Duration(seconds: 3), onTimeout: () => null);
    done.close();
  }

  /// Takes drives back that were released.
  void resume(List<String> roots) => _port?.send((roots, null));
  void stop() => _iso?.kill();

  static Future<void> _main((SendPort, List<String>, String) a) async {
    final (out, roots, cache) = a;
    final rx = ReceivePort();
    out.send(rx.sendPort);
    var index = NameIndex.load(cache) ?? NameIndex();
    var busy = false;
    var latest = -1;
    final watches = <String, StreamSubscription<FileSystemEvent>>{}, released = <String>{};
    // Some programs make files without pause, so new names are added together:
    // every few seconds, or when someone searches. The scan would add them
    // twice, so they are also kept until it is over.
    final fresh = <String, bool>{}, pending = <String, bool>{};
    NameIndex? crawling;
    Timer? soon;
    void flush() {
      soon?.cancel();
      soon = null;
      if (busy && pending.length < 100000) pending.addAll(fresh);
      if (index != crawling && fresh.isNotEmpty) index.insertAll(fresh);
      fresh.clear();
    }

    void insert(String path, bool d) {
      fresh[path] = d;
      soon ??= Timer(const Duration(seconds: 5), flush);
    }

    var watching = false;
    void watch(String r) {
      if (released.contains(r) || watches.containsKey(r)) return;
      try {
        watches[r] = Directory(r).watch(events: FileSystemEvent.create | FileSystemEvent.move, recursive: true).listen((e) {
          final path = e is FileSystemMoveEvent ? e.destination : e.path;
          if (path == null || _skip(path)) return;
          insert(path, e.isDirectory);
        }, onError: (Object _) {}, onDone: () => watches.remove(r));
      } catch (_) {}
    }

    out.send((index.count, index.count > 0, index.count == 0));

    Future<void> build() async {
      if (busy) return;
      busy = true;
      final next = NameIndex();
      // The very first time, searches see the list while it grows, and someone
      // may be waiting for it. Later it only catches up, in the background.
      final first = index.count == 0;
      if (first) index = next;
      crawling = next;
      out.send((index.count, index.count > 0, first));
      await _crawl(next, roots, released, first ? () => out.send((next.count, true, true)) : null);
      flush();
      index = next;
      crawling = null;
      if (pending.isNotEmpty) index.insertAll(pending);
      pending.clear();
      busy = false;
      out.send((index.count, true, false));
      try {
        index.save(cache);
      } catch (_) {}
    }

    rx.listen((m) {
      switch (m) {
        case (int id, String q, String? under):
          latest = id;
          // Let newer keystrokes overtake this one.
          Timer.run(() {
            if (id != latest) return;
            flush();
            final row = under == null ? -1 : index.find(under);
            final hits = <Hit>[];
            if (under == null || row >= 0) {
              for (final i in index.search(q, under: row)) {
                final path = index.path(i);
                final s = FileStat.statSync(path);
                // Files deleted since the last scan drop out here.
                if (s.type == FileSystemEntityType.notFound) continue;
                final d = s.type == FileSystemEntityType.directory;
                hits.add(Hit(path, p.basename(path), d, d ? 0 : s.size, s.modified.millisecondsSinceEpoch));
              }
            }
            out.send((id, hits));
          });
        case (String path, bool d):
          insert(path, d);
        case 'rebuild':
          unawaited(build());
        case (List<String> gone, SendPort done):
          released.addAll(gone);
          unawaited(() async {
            for (final r in gone) {
              await watches.remove(r)?.cancel();
            }
            done.send(null);
          }());
        case (List<String> back, null):
          released.removeAll(back);
          if (watching) back.where(roots.contains).forEach(watch);
      }
    });
    // The list from last time is good enough while the app starts.
    if (index.count > 0) await Future<void>.delayed(const Duration(seconds: 20));
    await build();
    if (Platform.isWindows || Platform.isMacOS) {
      watching = true;
      roots.forEach(watch);
    }
  }

  static bool _skip(String path) => Platform.isMacOS
      ? _macPrivate.hasMatch(path)
      : _winPrivate.hasMatch(path);

  /// Where programs and Windows itself write all day. The scan at the next
  /// start still finds these.
  static final _winPrivate = RegExp(r'\\AppData\\|\\\$Recycle\.Bin\\|^.:\\(Windows|ProgramData)\\', caseSensitive: false);

  /// Inside of apps, photo libraries and the Library folder: nobody searches
  /// there, and looking makes the Mac ask for permission after permission.
  static final _macPrivate = RegExp(r'^/Users/[^/]+/Library/|/\.Trash/|\.(app|photoslibrary|musiclibrary|tvlibrary|xcodeproj|framework|bundle)/');

  /// With [tick] someone may be waiting; without, it takes a fifth of one
  /// processor at most.
  static Future<void> _crawl(NameIndex ix, List<String> roots, Set<String> released, void Function()? tick) async {
    final work = tick == null ? 10 : 30;
    final watch = Stopwatch()..start();
    for (final r in roots) {
      // Level by level: people keep their files near the top, system files lie
      // deep.
      final next = Queue<(String, int)>()..add((r, ix.add(r, -1, true)));
      while (next.isNotEmpty && !released.contains(r)) {
        final (dir, row) = next.removeFirst();
        try {
          for (final e in Directory(dir).listSync(followLinks: false)) {
            final name = p.basename(e.path);
            if (name == r'$Recycle.Bin' || name == 'System Volume Information' || name == '.IngUnTrash') continue;
            if (!Platform.isWindows && !Platform.isAndroid && (dir == '/' && const {'proc', 'sys', 'dev', 'run'}.contains(name))) continue;
            final isDir = e is Directory;
            final i = ix.add(name, row, isDir);
            if (isDir && !(Platform.isMacOS && _macPrivate.hasMatch('${e.path}/'))) next.add((e.path, i));
          }
        } catch (_) {
          // Folders we may not read are simply not searchable.
        }
        // Breathe: answer searches and leave the disk to others.
        final took = watch.elapsedMilliseconds;
        if (took > work) {
          await Future<void>.delayed(Duration(milliseconds: tick == null ? took * 4 : took));
          watch.reset();
          if (ix.count & 0xff < 8) tick?.call();
        }
      }
    }
  }
}
