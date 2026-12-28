import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'index/crew.dart';
import 'index/names.dart';
import 'index/query.dart';
import 'linux/system.dart';
import 'vfs.dart';

export 'index/query.dart' show Kind;

class Hit {
  const Hit(this.path, this.name, this.isDir, this.size, this.modified, {this.conn = '', this.local = true});
  final String path, name;
  final bool isDir;
  final int size, modified;

  /// Id of the connection it is on; empty = this device.
  final String conn;

  /// On a drive of this device that answers at once.
  final bool local;
}

/// How results are listed. [best]: names that begin with the words, then the
/// rest, both by name.
enum Order { best, name, newest, largest }

/// A question to the index.
class Ask {
  const Ask(this.text, {this.types, this.kind, this.order = Order.best, this.under, this.conn = ''});
  final String text;

  /// Only files with these extensions.
  final Set<String>? types;
  final Kind? kind;
  final Order order;

  /// Only what is in this folder, on [conn].
  final String? under;
  final String conn;
}

/// The answer: how many there are, and the first of them. [SearchService.more]
/// gets the others.
class Found {
  const Found(this.id, this.total, this.first, this.took);
  static const none = Found(-1, 0, [], Duration.zero);
  final int id, total;
  final List<Hit> first;
  final Duration took;
}

typedef _State = ({int indexed, bool ready, bool building, bool changed});

/// Talks to the isolate that owns the index, so building it and searching
/// never touch the UI. Listeners hear of new counts and new names.
class SearchService extends ChangeNotifier {
  SendPort? _port;
  Isolate? _iso;
  final _early = <Object>[];
  final _waiting = <int, Completer<Found>>{};
  final _pages = <(int, int), Completer<List<Hit>>>{};
  int _next = 0;
  int indexed = 0;

  /// There is something to search, though perhaps not all of it yet.
  bool ready = false;

  /// Places are being read for the first time.
  bool building = false;

  /// Goes up when names came or went.
  int revision = 0;

  /// [roots]: the drives of this device, of which [slow] may take long to
  /// answer (network drives). [folder] keeps the lists of names.
  Future<void> start(List<String> roots, String folder, {Set<String> slow = const {}}) async {
    final rx = ReceivePort();
    rx.listen((m) {
      switch (m) {
        case SendPort s:
          _port = s;
          _early.forEach(s.send);
          _early.clear();
        case (int id, Found f):
          _waiting.remove(id)?.complete(f);
        case (int id, int from, List<Hit> hits):
          _pages.remove((id, from))?.complete(hits);
        case _State s:
          indexed = s.indexed;
          ready = s.ready;
          building = s.building;
          if (s.changed) revision++;
          notifyListeners();
      }
    });
    building = true;
    _iso = await Isolate.spawn(_Keeper.run, (rx.sendPort, folder), debugName: 'search');
    drives(roots, slow: slow);
  }

  void _send(Object m) {
    if (_iso == null) return;
    final port = _port;
    port == null ? _early.add(m) : port.send(m);
  }

  Future<Found> query(Ask q) {
    if (_iso == null) return Future.value(Found.none);
    final id = _next++;
    // Only the latest question matters while someone types.
    for (final c in _waiting.values) {
      c.complete(Found.none);
    }
    _waiting.clear();
    final c = _waiting[id] = Completer<Found>();
    _send((id, q));
    return c.future;
  }

  /// Results from number [from] on, up to [page] of them; empty when a newer
  /// question or a change of the index has replaced this answer.
  Future<List<Hit>> more(Found f, int from) {
    final c = _pages[(f.id, from)] ??= Completer<List<Hit>>();
    _send((f.id, from));
    return c.future;
  }

  static const page = 100;

  /// Something at [path] came, went or changed, on this device or a server.
  void touched(String path, [String conn = '']) => _send((conn, path));

  /// Someone is about to search: looks at what may have changed unseen.
  void refresh() => _send('refresh');

  /// The drives there are now.
  void drives(List<String> roots, {Set<String> slow = const {}}) => _send((roots, slow));

  /// Also finds what is on a server. [visit] = it was just opened, so this is a
  /// good time to read its folders; without, only what is known from before.
  void server(ConnSpec c, {bool visit = false}) => _send((c, visit));

  /// Stops reading a server; [forget] also drops its names.
  void leave(String conn, {bool forget = false}) => _send((conn, forget));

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
  void resume(List<String> roots) => _send((roots, null));
  void stop() => _iso?.kill();
}

/// One drive or server and its names.
class _Place {
  _Place(this.root, this.file, this.crew, {this.conn = '', this.slow = false});
  final String root, file, conn;

  /// Answers late or not at all: servers and network drives.
  final bool slow;
  final Crew crew;
  NameIndex names = NameIndex();

  /// Unplugged or let go of; its names are kept for its return.
  bool away = false;
  bool scanning = false, scannedOnce = false, tried = false, flushing = false;

  /// Someone waits for the scan.
  bool hurry = false;

  /// Raised to end a scan.
  int stop = 0;
  Completer<void>? ended;
  DateTime last = DateTime(2000);

  /// The system tells what changes here.
  StreamSubscription<FileSystemEvent>? watch;

  /// It could not tell everything.
  bool missed = false;

  /// Folders that changed. In [quiet] ones programs write all day, so they
  /// wait until someone searches.
  final dirty = <String>{}, quiet = <String>{};

  /// Changed during a scan, which may have read them before that.
  final again = <String>{};
  static const most = 20000;

  bool get isServer => conn.isNotEmpty;
  String get sep => isServer ? '/' : Platform.pathSeparator;
  p.Context get paths => isServer ? p.posix : p.context;
  bool get visible => !away && names.count > 0;
}

/// Lives in its own isolate and keeps the names.
class _Keeper {
  _Keeper(this.out, this.folder);
  final SendPort out;
  final String folder;
  final places = <String, _Place>{};

  /// Reads this device's own drives, all of them together.
  final crew = Crew((Platform.numberOfProcessors ~/ 2).clamp(1, 4));
  final started = Stopwatch()..start();

  static Future<void> run((SendPort, String) a) async {
    final k = _Keeper(a.$1, a.$2);
    Directory(k.folder).createSync(recursive: true);
    final rx = ReceivePort();
    a.$1.send(rx.sendPort);
    rx.listen(k._hear);
  }

  void _hear(Object? m) {
    switch (m) {
      case (int id, Ask q):
        latest = id;
        // Let newer keystrokes overtake this one.
        Timer.run(() {
          if (id == latest) _answer(id, q);
        });
      case (int id, int from):
        out.send((id, from, id == _shown ? _page(from) : const <Hit>[]));
      case 'refresh':
        _refresh();
      case (String conn, String path):
        _touch(path, conn);
      case (List<String> roots, Set<String> slow):
        _drives(roots, slow);
      case (List<String> gone, SendPort done):
        unawaited(_release(gone).whenComplete(() => done.send(null)));
      case (List<String> back, null):
        for (final r in back) {
          final x = places[r];
          if (x != null && x.away) _return(x);
        }
      case (ConnSpec c, bool visit):
        _server(c, visit);
      case (String conn, bool forget):
        final x = places['$conn:'];
        if (x == null) return;
        x.stop++;
        if (forget) {
          places.remove('$conn:');
          _delete(x.file);
        }
        _tell(changed: forget);
    }
  }

  // ---- places

  String _file(String key) => p.join(folder, '${sha1.convert(utf8.encode(key)).toString().substring(0, 20)}.idx');

  static void _delete(String file) {
    try {
      File(file).deleteSync();
    } on FileSystemException {
      // It was never saved.
    }
  }

  void _load(_Place x) {
    final names = NameIndex.load(x.file);
    if (names != null && names.count > 0 && names.name(0) == x.root) x.names = names;
  }

  void _drives(List<String> roots, Set<String> slow) {
    for (final x in places.values) {
      if (!x.isServer && !roots.contains(x.root)) _leave(x);
    }
    for (final r in roots) {
      final known = places[r];
      if (known != null) {
        if (known.away) _return(known);
        continue;
      }
      final late = slow.contains(r);
      final x = places[r] = _Place(r, _file(r), late ? Crew(3) : crew, slow: late);
      _load(x);
      _watch(x);
      // The list from last time is good enough while the app starts.
      final wait = !x.names.settled ? Duration.zero : Duration(seconds: max(0, 20 - started.elapsed.inSeconds));
      Timer(wait, () => _scan(x));
    }
    _tell(changed: true);
  }

  Future<void> _leave(_Place x) async {
    x.away = true;
    x.stop++;
    final w = x.watch;
    x.watch = null;
    await w?.cancel();
    if (x.scanning) await (x.ended ??= Completer()).future;
  }

  Future<void> _release(List<String> gone) async {
    await Future.wait([for (final r in gone) if (places[r] case final x?) _leave(x)]);
    _tell(changed: true);
  }

  void _return(_Place x) {
    x.away = false;
    _watch(x);
    _tell(changed: true);
    unawaited(_scan(x));
  }

  void _server(ConnSpec c, bool visit) {
    final key = '${c.id}:', root = c.startPath.isEmpty ? '/' : c.startPath;
    var x = places[key];
    if (x == null || x.root != root) {
      x?.stop++;
      // One reader: servers often allow few sign-ins at a time.
      x = places[key] = _Place(root, _file(key), Crew(1, c), conn: c.id, slow: true);
      _load(x);
      _tell(changed: true);
    }
    x.crew.server = c;
    if (visit && DateTime.now().difference(x.last) > const Duration(hours: 1)) unawaited(_scan(x));
  }

  void _refresh() {
    for (final x in places.values) {
      if (x.away || x.isServer) continue;
      x.dirty.addAll(x.quiet);
      x.quiet.clear();
      final age = DateTime.now().difference(x.last);
      if (!x.scannedOnce || x.missed || (x.watch == null && age > Duration(minutes: x.slow ? 30 : 2))) {
        x.hurry = true;
        unawaited(_scan(x));
      }
    }
    _soon(Duration.zero);
  }

  // ---- reading folders

  /// Reads all folders, level by level: people keep their files near the top,
  /// system files lie deep.
  Future<void> _scan(_Place x) async {
    if (x.scanning || x.away) return;
    x.scanning = true;
    final run = x.stop, first = !x.scannedOnce && !x.names.settled;
    x.missed = false;
    if (x.names.count == 0) x.names.add(x.root, -1, true);
    _tell();
    x.names.beginScan();
    var ok = true;
    try {
      ok = await _read(x, [(0, x.root)], run, fast: first);
    } finally {
      x.names.endScan();
    }
    if (run == x.stop && ok) {
      x.scannedOnce = true;
      x.last = DateTime.now();
      if (!x.flushing && x.names.gone > 5000 + x.names.count ~/ 5) {
        x.names = x.names.compact();
        _shown = -1;
      }
      final names = x.names;
      await names.settle(_pause);
      x.scanning = false;
      // What changed while the scan was on its way: it may have looked before.
      x.dirty.addAll(x.again);
      x.again.clear();
      await _flush(x);
      if (names == x.names) _save(x);
    }
    // A server that said no is not asked again with every folder.
    if (!ok && x.isServer) x.last = DateTime.now().subtract(const Duration(minutes: 50));
    x
      ..scanning = false
      ..hurry = false
      ..tried = true;
    if (x.names.count == 1 && !x.flushing) x.names = NameIndex();
    x.ended?.complete();
    x.ended = null;
    _tell(changed: true);
  }

  static void _save(_Place x) {
    try {
      x.names.save(x.file);
    } on FileSystemException {
      // It will be read again at the next start.
    }
  }

  static Future<void> _pause() => _clock.elapsedMilliseconds < 8
      ? Future.value()
      : Future<void>(() => _clock.reset());
  static final _clock = Stopwatch()..start();

  /// Reads [start] and all folders in them. False if the first one can't be read.
  Future<bool> _read(_Place x, List<Folder> start, int run, {bool fast = false, bool deep = true}) async {
    final names = x.names, queue = Queue<Folder>.of(start);
    final top = {for (final f in start) f.$1};
    final busy = <Future<void>>{};
    final saved = Stopwatch()..start();
    // Drives inside the home folder are read on their own, or are servers.
    final mounts = Platform.isLinux && !x.isServer ? {for (final m in Mount.all()) m.path} : null;
    var ok = true, told = 0, rest = const Duration(seconds: 30);
    void take(Uint8List b, Map<int, String> paths) {
      final r = ListingReader(b), known = names.scanning ? null : names.childrenOf(paths.keys);
      while (r.more) {
        final (dir, n) = r.folder();
        if (n < 0) {
          if (dir == 0 && top.contains(0)) ok = false;
          continue;
        }
        final path = paths[dir]!;
        final changed = names.merge(dir, r, n, (row, isNew) {
          // Asked for a few folders: of what is in them only new ones matter.
          if (!deep && !isNew) return;
          final to = path.endsWith(x.sep) ? '$path${names.name(row)}' : '$path${x.sep}${names.name(row)}';
          if (Platform.isMacOS && !x.isServer && _macPrivate.hasMatch('$to/')) return;
          if (mounts != null && (mounts.contains(to) || _linuxPrivate.hasMatch('$to/'))) return;
          // Links on a server can lead in circles.
          if (x.isServer && to.length - to.replaceAll('/', '').length > 25) return;
          queue.add((row, to));
        }, known?[dir]);
        if (changed > 0) _news = true;
      }
    }

    while (queue.isNotEmpty || busy.isNotEmpty) {
      if (x.stop != run) queue.clear();
      final quick = fast || x.hurry;
      final hands = x.isServer ? 1 : (quick ? x.crew.size + 2 : 1);
      while (queue.isNotEmpty && busy.length < hands) {
        // Small loads while there is little to share out.
        final n = min(queue.length, x.slow ? 4 : (queue.length < 200 ? 4 : 32));
        final load = [for (var i = 0; i < n; i++) queue.removeFirst()];
        final paths = {for (final (row, path) in load) row: path};
        late final Future<void> f;
        f = x.crew.read(load, yielding: deep).then((b) {
          busy.remove(f);
          if (x.stop == run) take(b, paths);
        });
        busy.add(f);
      }
      if (busy.isEmpty) break;
      final took = Stopwatch()..start();
      await Future.any(busy);
      // In the background: a third of one processor at most.
      if (!quick && !x.slow) await Future<void>.delayed(Duration(milliseconds: 2 * took.elapsedMilliseconds + 1));
      if (started.elapsedMilliseconds - told > 500) {
        told = started.elapsedMilliseconds;
        _tell(changed: fast && _news);
      }
      // Closed in the middle of the first scan, the app has something to show
      // at the next start.
      if (deep && fast && x.stop == run && saved.elapsed > rest) {
        _save(x);
        saved.reset();
        rest *= 2;
      }
    }
    return ok && x.stop == run;
  }

  // ---- changes

  /// Folders with changes are read again together: some programs make files
  /// without pause.
  Timer? _timer;
  bool _flushing = false, _news = false;
  int _earliest = 0;

  void _soon([Duration wait = const Duration(seconds: 1)]) {
    if (_timer != null && wait > Duration.zero) return;
    _timer?.cancel();
    final hold = wait == Duration.zero ? 0 : max(0, _earliest - started.elapsedMilliseconds);
    _timer = Timer(wait + Duration(milliseconds: hold), () async {
      _timer = null;
      if (_flushing) return _soon();
      _flushing = true;
      final w = Stopwatch()..start();
      for (final x in [...places.values]) {
        // Nobody waits for a server.
        x.slow ? unawaited(_flush(x)) : await _flush(x);
      }
      _flushing = false;
      // A tenth of the time at most goes into this.
      _earliest = started.elapsedMilliseconds + 10 * w.elapsedMilliseconds;
    });
  }

  Future<void> _flush(_Place x) async {
    if (x.dirty.isEmpty || x.flushing || x.away || x.names.count == 0) return;
    if (x.dirty.length > _Place.most) {
      x.dirty.clear();
      x.missed = true;
      return;
    }
    final names = x.names, rows = <int, String>{}, many = x.dirty.length > 30;
    x.flushing = true;
    if (many) names.beginScan();
    try {
      for (var d in x.dirty) {
        while (true) {
          final row = names.find(d, anyCase: Platform.isWindows, separator: x.sep);
          if (row >= 0) {
            rows[row] = d;
            break;
          }
          // Not known yet: then something above it is new.
          final up = x.paths.dirname(d);
          if (up == d) break;
          d = up;
        }
      }
      if (x.scanning) x.again.addAll(x.dirty);
      x.dirty.clear();
      if (rows.isNotEmpty) await _read(x, [for (final e in rows.entries) (e.key, e.value)], x.stop, deep: false);
    } finally {
      if (many) names.endScan();
      x.flushing = false;
    }
    if (names.unsettled > 5000 && names.settled) await names.settle(_pause);
    if (_news) _tell(changed: true);
  }

  void _touch(String path, String conn) {
    _Place? at;
    for (final x in places.values) {
      if (x.conn != conn || x.away || !(x.paths.isWithin(x.root, path) || x.paths.equals(x.root, path))) continue;
      if (at == null || x.root.length > at.root.length) at = x;
    }
    if (at == null) return;
    at.dirty.add(at.paths.equals(at.root, path) ? at.root : at.paths.dirname(path));
    _soon();
  }

  void _watch(_Place x) {
    if (x.slow || x.watch != null || x.away || !(Platform.isWindows || Platform.isMacOS)) return;
    void lost() {
      x.missed = true;
      if (x.watch == null) return;
      x.watch = null;
      if (!x.away) Timer(const Duration(seconds: 30), () => _watch(x));
    }

    try {
      x.watch = Directory(x.root).watch(events: FileSystemEvent.create | FileSystemEvent.move | FileSystemEvent.delete, recursive: true).listen((e) {
        _changed(x, e.path);
        if (e is FileSystemMoveEvent && e.destination != null) _changed(x, e.destination!);
      }, onError: (Object _) => x.missed = true, onDone: lost);
    } catch (_) {
      x.missed = true;
    }
  }

  void _changed(_Place x, String path) {
    if (Platform.isMacOS && _macPrivate.hasMatch(path)) return;
    final dir = p.dirname(path);
    if (Platform.isWindows && _winPrivate.hasMatch(path)) {
      // The lists themselves are saved there too.
      if (x.quiet.length <= _Place.most && dir != folder) x.quiet.add(dir);
      return;
    }
    x.dirty.add(dir);
    _soon();
  }

  /// Where programs and Windows itself write all day.
  static final _winPrivate = RegExp(r'\\AppData\\|\\\$Recycle\.Bin\\|^.:\\(Windows|ProgramData)\\', caseSensitive: false);

  /// Inside of apps, photo libraries and the Library folder: nobody searches
  /// there, and looking makes the Mac ask for permission after permission.
  static final _macPrivate = RegExp(r'^/Users/[^/]+/Library/|/\.Trash/|\.(app|photoslibrary|musiclibrary|tvlibrary|xcodeproj|framework|bundle)/');

  /// What programs keep for themselves, and the bins.
  static final _linuxPrivate = RegExp(r'^(/var)?/home/[^/]+/(\.cache|\.local/share/Trash|\.var/app/[^/]+/cache)/|/\.Trash-\d+/');

  // ---- answers

  int latest = -1;

  /// The question whose results are at hand.
  int _shown = -1;

  /// Results as place and row in one number, as far as they were needed.
  final _merged = <int>[];
  var _lists = <(int place, _Place, Uint32List rows, int starts)>[];
  var _at = <int>[];
  Ask _ask = const Ask('');
  bool _starts = true;

  void _answer(int id, Ask a) {
    final w = Stopwatch()..start();
    final q = Query(a.text, types: a.types, only: a.kind);
    _ask = a;
    _shown = id;
    _merged.clear();
    _lists = [];
    if (!q.isEmpty) {
      var n = 0;
      for (final x in places.values) {
        if (!x.visible) continue;
        var under = -1;
        if (a.under != null) {
          if (x.conn != a.conn) continue;
          under = x.names.find(a.under!, anyCase: Platform.isWindows && !x.isServer, separator: x.sep);
          if (under < 0) continue;
        }
        final names = x.names, rows = names.match(q, under: under);
        if (rows.isEmpty) continue;
        final (list, starts) = switch (a.order) {
          Order.best => names.byName(rows, q),
          Order.name => names.byName(rows),
          Order.newest => (NameIndex.byValue(rows, names.time), 0),
          Order.largest => (NameIndex.byValue(rows, names.rawSize), 0),
        };
        _lists.add((n++, x, list, starts));
      }
    }
    _at = List.filled(_lists.length, 0);
    _starts = true;
    final total = _lists.fold(0, (s, l) => s + l.$3.length);
    out.send((id, Found(id, total, _page(0), w.elapsed)));
  }

  List<Hit> _page(int from) {
    final to = from + SearchService.page;
    _mergeTo(to);
    return [
      for (final m in _merged.skip(from).take(SearchService.page))
        if (_lists[m >> 32] case (_, final x, _, _))
          Hit(x.names.path(m & 0xffffffff, x.sep), x.names.name(m & 0xffffffff), x.names.isDir(m & 0xffffffff), x.names.size(m & 0xffffffff),
              x.names.time(m & 0xffffffff) * 1000,
              conn: x.conn, local: !x.slow)
    ];
  }

  /// Merges the lists of all places, up to [n] results.
  void _mergeTo(int n) {
    int end(int i) => _starts ? _lists[i].$4 : _lists[i].$3.length;
    while (_merged.length < n) {
      var best = -1;
      for (var i = 0; i < _lists.length; i++) {
        if (_at[i] < end(i) && (best < 0 || _compare(i, best) < 0)) best = i;
      }
      if (best < 0) {
        if (!_starts) return;
        _starts = false;
        continue;
      }
      _merged.add(best << 32 | _lists[best].$3[_at[best]++]);
    }
  }

  int _compare(int i, int j) {
    final a = _lists[i].$2.names, b = _lists[j].$2.names, r = _lists[i].$3[_at[i]], s = _lists[j].$3[_at[j]];
    return switch (_ask.order) {
      Order.newest => b.time(s) - a.time(r),
      Order.largest => b.rawSize(s) - a.rawSize(r),
      _ => NameIndex.compare(a, r, b, s),
    };
  }

  void _tell({bool changed = false}) {
    if (changed) _news = false;
    var n = 0, building = false;
    for (final x in places.values) {
      if (x.away) continue;
      n += max(0, x.names.alive - 1);
      if (!x.slow && !x.tried && !x.names.settled) building = true;
    }
    out.send((indexed: n, ready: n > 0, building: building, changed: changed));
  }
}
