import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart' show protected;
import 'package:path/path.dart' as p;

import 'local_fs.dart';
import 'linux/copy.dart';
import 'mac_copy.dart';
import 'mark.dart';
import 'rename.dart';
import 'vfs.dart';
import 'win_copy.dart';

/// Ending of a file that is still arriving.
const partSuffix = '.ingunpart';

enum Conflict { replace, skip, keepBoth }

/// What the transfer isolate needs to know; plain data only.
class JobSpec {
  JobSpec({required this.sources, required this.from, required this.to, required this.destDir, required this.move,
      this.conflict = Conflict.keepBoth, this.parallel = 4, this.names, this.mark = true});
  final List<Entry> sources;
  final ConnSpec? from, to;
  final String destDir;
  final bool move;
  final Conflict conflict;

  /// Files handled at the same time.
  final int parallel;

  /// Names at the destination when they differ from the sources.
  final List<String>? names;

  /// Note on files from another device that they are foreign.
  final bool mark;
}

class Progress {
  const Progress(this.files, this.totalFiles, this.bytes, this.totalBytes, this.current, this.scanning);
  final int files, totalFiles, bytes, totalBytes;
  final String current;
  final bool scanning;
}

class JobResult {
  JobResult(this.pairs, this.errors, this.clean, this.cancelled);

  /// Finished top-level items as (source, destination).
  final List<(String, String)> pairs;
  final List<String> errors;

  /// True when nothing existing was replaced or merged into and nothing was
  /// skipped, so the job can be undone exactly.
  final bool clean;
  final bool cancelled;
}

enum JobState { queued, running, paused, done, failed, cancelled }

/// Handle the UI keeps for one transfer.
class TransferJob {
  TransferJob(this.spec, this.title);
  final JobSpec spec;
  final String title;
  JobState state = JobState.queued;
  Progress progress = const Progress(0, 0, 0, 0, '', true);
  JobResult? result;
  double speed = 0;
  SendPort? _ctl;
  Isolate? _iso;
  final done = Completer<JobResult>();
  void Function()? onChange;
  int _lastBytes = 0;
  DateTime _lastAt = DateTime.now();

  bool get active => state == JobState.running || state == JobState.paused || state == JobState.queued;

  /// How long it has been running.
  Duration get age => _began == null ? Duration.zero : DateTime.now().difference(_began!);
  DateTime? _began;

  @protected
  void begin() {
    state = JobState.running;
    _began = DateTime.now();
    _lastAt = DateTime.now();
    onChange?.call();
  }

  @protected
  void report(Progress pr) {
    final now = DateTime.now();
    final dt = now.difference(_lastAt).inMilliseconds;
    if (dt > 200) {
      final v = (pr.bytes - _lastBytes) * 1000 / dt;
      // Weighed by time, so one short burst does not count as much as a long wait.
      final old = speed == 0 ? 0.0 : exp(-dt / 2000);
      speed = speed * old + v * (1 - old);
      _lastBytes = pr.bytes;
      _lastAt = now;
    }
    progress = pr;
    onChange?.call();
  }

  Future<void> run() async {
    begin();
    final port = ReceivePort();
    final sub = port.listen((m) {
      switch (m) {
        case SendPort s:
          _ctl = s;
          if (state == JobState.cancelled) s.send('cancel');
          if (state == JobState.paused) s.send('pause');
        case Progress pr:
          report(pr);
        case JobResult r:
          finish(r);
        case List<dynamic> err:
          finish(JobResult([], ['${err.first}'], false, false));
      }
    });
    _iso = await Isolate.spawn(_worker, (spec, port.sendPort), onError: port.sendPort, debugName: 'transfer');
    await done.future;
    _iso?.kill();
    await sub.cancel();
    port.close();
  }

  @protected
  void finish(JobResult r) {
    if (done.isCompleted) return;
    result = r;
    state = r.cancelled ? JobState.cancelled : (r.errors.isEmpty ? JobState.done : JobState.failed);
    done.complete(r);
    onChange?.call();
  }

  void pause() {
    if (state != JobState.running) return;
    state = JobState.paused;
    speed = 0;
    _ctl?.send('pause');
    onChange?.call();
  }

  void resume() {
    if (state != JobState.paused) return;
    state = JobState.running;
    _ctl?.send('resume');
    onChange?.call();
  }

  void cancel() {
    if (!active) return;
    if (state == JobState.queued) {
      finish(JobResult([], [], false, true));
      return;
    }
    state = JobState.cancelled;
    _ctl?.send('cancel');
    onChange?.call();
  }
}

class _Cancelled implements Exception {}

class _File {
  _File(this.src, this.dst, this.root);
  final Entry src;
  final String dst;
  final int root;
}

Future<void> _worker((JobSpec, SendPort) a) async {
  final (spec, out) = a;
  final ctl = ReceivePort();
  out.send(ctl.sendPort);
  final e = CopyEngine(spec, out.send);
  ctl.listen(e.control);
  final r = await e.run();
  out.send(r);
  ctl.close();
}

/// Runs one job. Each worker owns its own connection, files are found while
/// earlier ones already copy, and at most [_maxQueue] wait in memory, so a
/// million-file job costs no more memory than a small one.
class CopyEngine {
  CopyEngine(this.spec, this.send);
  final JobSpec spec;
  final void Function(Object) send;

  static const _maxQueue = 2000;
  static const _part = partSuffix;

  final _queue = Queue<_File>();
  final _errors = <String>[];
  int _errorCount = 0;
  bool _scanDone = false;
  bool _cancel = false;

  /// Whether cancelling left something undone; it can come too late for that.
  bool _cut = false;
  bool _clean = true;
  Completer<void>? _pause;
  Completer<void>? _changed;
  int _files = 0, _total = 0, _bytes = 0, _totalBytes = 0;
  String _current = '';
  final _failedRoots = <int>{};
  final _watch = Stopwatch()..start();
  int _lastSent = -1000;
  final cancelFlag = CancelFlag();

  bool get _local => spec.from == null && spec.to == null;

  void control(dynamic m) {
    if (m == 'pause') _pause ??= Completer<void>();
    if (m == 'resume' || m == 'cancel') {
      if (m == 'cancel') {
        _cancel = true;
        cancelFlag.set();
      }
      _pause?.complete();
      _pause = null;
      _notify();
    }
  }

  void _notify() {
    final c = _changed;
    _changed = null;
    c?.complete();
  }

  Future<void> _wait() => (_changed ??= Completer<void>()).future;

  Future<void> _gate() async {
    while (_pause != null && !_cancel) {
      await _pause!.future;
    }
    if (_cancel) throw _Cancelled();
  }

  void _report([bool force = false]) {
    final t = _watch.elapsedMilliseconds;
    if (!force && t - _lastSent < 200) return;
    _lastSent = t;
    send(Progress(_files, _total, _bytes, _totalBytes, _current, !_scanDone));
  }

  void _error(int root, String path, Object e) {
    _errorCount++;
    _failedRoots.add(root);
    // Keep a readable sample; a dead link would otherwise log every file.
    if (_errors.length < 200) _errors.add('$path: ${describeError(e)}');
  }

  Future<String> _free(Vfs v, String dir, String name, bool isDir, Set<String> taken) async {
    final dot = isDir ? -1 : name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name, ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 2;; i++) {
      final n = '$stem ($i)$ext';
      final path = v.join(dir, n);
      if (!taken.contains(path) && await v.stat(path) == null) return n;
    }
  }

  Future<JobResult> run() async {
    final src = Vfs.open(spec.from), dst = Vfs.open(spec.to);
    final pairs = <(int, String, String)>[];
    final dirsToRemove = <(int, Entry)>[];
    try {
      final workers = [for (var i = 0; i < spec.parallel.clamp(1, 16); i++) _pump(i)];
      try {
        await _scan(src, dst, pairs, dirsToRemove);
      } on _Cancelled {
        // Workers notice on their own.
        _cut = true;
      } catch (e) {
        _error(-1, spec.destDir, e);
      }
      _scanDone = true;
      _notify();
      await Future.wait(workers);
      if (_cancel && (_queue.isNotEmpty || (spec.move && dirsToRemove.isNotEmpty))) _cut = true;
      if (spec.move && !_cancel) {
        // Deepest first; a folder that still holds a failed file stays.
        for (final (root, d) in dirsToRemove.reversed) {
          if (_failedRoots.contains(root)) continue;
          try {
            if ((await src.list(d.path)).isEmpty) await src.delete(d);
          } catch (e) {
            _error(root, d.path, e);
          }
        }
      }
    } finally {
      await src.close();
      await dst.close();
      cancelFlag.free();
    }
    _report(true);
    if (_errorCount > _errors.length) _errors.add('… +${_errorCount - _errors.length}');
    return JobResult([for (final (i, a, b) in pairs) if (!_failedRoots.contains(i)) (a, b)], _errors,
        _clean && _errorCount == 0 && !_cut, _cut);
  }

  Future<void> _scan(Vfs src, Vfs dst, List<(int, String, String)> pairs, List<(int, Entry)> dirs) async {
    final sameFs = spec.from?.id == spec.to?.id;
    final taken = <String>{};
    for (var i = 0; i < spec.sources.length; i++) {
      await _gate();
      final e = spec.sources[i];
      var name = spec.names?[i] ?? e.name;
      try {
        var target = _place(dst, spec.destDir, name);
        final same = sameFs && _samePath(e.path, target);
        if (sameFs && e.isDir && _inside(e.path, spec.destDir)) {
          throw VfsException('A folder cannot be placed inside itself', permanent: true);
        }
        if (same && spec.move) continue;
        final existing = taken.contains(target) ? e : await dst.stat(target);
        if (existing != null) {
          if (same || spec.conflict == Conflict.keepBoth) {
            name = await _free(dst, spec.destDir, name, e.isDir, taken);
            target = _place(dst, spec.destDir, name);
          } else {
            _clean = false;
            if (existing.isDir != e.isDir) {
              throw VfsException('A file and a folder share this name', permanent: true);
            }
            if (spec.conflict == Conflict.skip && !e.isDir) continue;
          }
        }
        taken.add(target);
        if (spec.move && sameFs && (existing == null || spec.conflict == Conflict.keepBoth)) {
          // Same storage: a rename moves any amount of data at once.
          try {
            await dst.rename(e.path, target);
            pairs.add((i, e.path, target));
            _total++;
            _files++;
            _current = e.name;
            _report();
            continue;
          } catch (_) {
            // Another drive; copy instead.
          }
        }
        pairs.add((i, e.path, target));
        if (_isLink(e)) {
          await _copyLink(e, target);
        } else if (e.isDir) {
          await _walk(src, dst, e, target, i, dirs);
        } else {
          await _add(_File(e, target, i));
        }
      } on _Cancelled {
        rethrow;
      } catch (err) {
        _error(i, e.path, err);
      }
    }
  }

  /// Where [name] goes inside [dir]. The other device chose the name, so one
  /// that could lead out of the folder is refused.
  String _place(Vfs dst, String dir, String name) {
    final local = spec.to == null, foreign = spec.from != null;
    final target = dst.join(dir, name);
    final ok = foreign
        ? validName(name) && !(name.contains(r'\') && (!local || Platform.isWindows)) && !(!local && RegExp(r'[\x00-\x1f]').hasMatch(name))
        : validName(name, windows: false);
    if (!ok || (local && !p.isWithin(dir, target))) throw VfsException('This name cannot be used here', permanent: true);
    return target;
  }

  static bool _samePath(String a, String b) =>
      caseless ? a == b || a.toLowerCase() == b.toLowerCase() || p.equals(a, b) : a == b;
  static bool _inside(String dir, String path) =>
      path == dir || path.startsWith(dir.endsWith('/') || dir.endsWith(r'\') ? dir : '$dir${dir.contains(r'\') ? r'\' : '/'}');

  Future<void> _walk(Vfs src, Vfs dst, Entry dir, String target, int root, List<(int, Entry)> dirs) async {
    await _gate();
    await dst.mkdir(target);
    dirs.add((root, dir));
    List<Entry> kids;
    final links = <Entry>{};
    try {
      kids = (await src.list(dir.path)).toList();
    } catch (e) {
      _error(root, dir.path, e);
      return;
    }
    kids.removeWhere((k) => _isLink(k) && links.add(k));
    for (final k in links) {
      try {
        await _copyLink(k, _place(dst, target, k.name));
      } catch (e) {
        _error(root, k.path, e);
      }
    }
    for (final k in kids) {
      if (k.isDir) continue;
      final String to;
      try {
        to = _place(dst, target, k.name);
      } catch (e) {
        _error(root, k.path, e);
        continue;
      }
      await _add(_File(k, to, root));
    }
    for (final k in kids) {
      if (!k.isDir) continue;
      if (spec.from == null && FileSystemEntity.isLinkSync(longPath(k.path))) {
        _error(root, k.path, 'Link skipped');
        continue;
      }
      try {
        await _walk(src, dst, k, _place(dst, target, k.name), root, dirs);
      } on _Cancelled {
        rethrow;
      } catch (e) {
        _error(root, k.path, e);
      }
    }
  }

  /// A link stays a link between local folders; programs on a Mac are full of
  /// them and break when they turn into copies.
  bool _isLink(Entry e) => _local && !Platform.isWindows && FileSystemEntity.isLinkSync(e.path);

  Future<void> _copyLink(Entry e, String target) async {
    final to = Link(target);
    final there = FileSystemEntity.typeSync(target, followLinks: false);
    if (there != FileSystemEntityType.notFound) {
      if (spec.conflict == Conflict.skip) return;
      if (there == FileSystemEntityType.directory) throw VfsException('A file and a folder share this name', permanent: true);
      await (there == FileSystemEntityType.link ? to : File(target)).delete();
    }
    await to.create(await Link(e.path).target());
    if (spec.move) await Link(e.path).delete();
    _total++;
    _files++;
    _report();
  }

  Future<void> _add(_File f) async {
    while (_queue.length >= _maxQueue) {
      await _wait();
      await _gate();
    }
    _total++;
    _totalBytes += f.src.size;
    _queue.add(f);
    _notify();
  }

  Future<void> _pump(int index) async {
    Vfs? src, dst;
    try {
      while (true) {
        if (_cancel) return;
        if (_queue.isEmpty) {
          if (_scanDone) return;
          await _wait();
          continue;
        }
        final f = _queue.removeFirst();
        _notify();
        _current = f.src.name;
        try {
          await _gate();
          src ??= Vfs.open(spec.from);
          dst ??= Vfs.open(spec.to);
          await _copy(src, dst, f);
          if (spec.move) {
            await _gate();
            await src.delete(f.src);
          }
          _files++;
        } on _Cancelled {
          _cut = true;
          return;
        } catch (e) {
          _error(f.root, f.src.path, e);
        }
        _report();
      }
    } finally {
      await src?.close();
      await dst?.close();
    }
  }

  Future<void> _copy(Vfs src, Vfs dst, _File f) async {
    // The first level was settled in _scan; inside merged folders each file
    // follows the same choice.
    if (!_clean && spec.conflict == Conflict.skip && await dst.stat(f.dst) != null) {
      _bytes += f.src.size;
      return;
    }
    // Written under a temporary name first: an interrupted copy never leaves
    // a broken file under the real one, nor harms the file being replaced.
    final tmp = '${f.dst}$_part';
    var counted = 0;
    void count(int n) {
      counted += n;
      _bytes += n;
      _report();
    }

    try {
      if (_local) {
        if (Platform.isWindows) {
          final before = counted;
          final ok = await winCopy(longPath(f.src.path), longPath(tmp), cancelFlag, (done) => count(before + done - counted));
          if (!ok) throw _Cancelled();
        } else if (Platform.isMacOS && macClone(f.src.path, tmp) || Platform.isLinux && linuxClone(f.src.path, tmp)) {
          count(f.src.size);
        } else if (f.src.size < 8 * 1024 * 1024) {
          // The system copies small files without passing them through us.
          await File(f.src.path).copy(tmp);
          count(f.src.size);
        } else {
          await dst.write(tmp, _metered(src.read(f.src.path), count));
          if (Platform.isMacOS) macCopyAttributes(f.src.path, tmp);
          if (Platform.isLinux) linuxCopyMode(f.src.path, tmp);
        }
      } else {
        await _stream(src, dst, f, tmp, count, () {
          _bytes -= counted;
          counted = 0;
        });
      }
      if (_cancel) throw _Cancelled();
      if (spec.to != null) {
        // Servers differ on renaming over an existing file.
        final old = _clean ? null : await dst.stat(f.dst);
        if (old != null) await dst.delete(old);
      }
      if (spec.mark && spec.from != null && spec.to == null) markForeign(tmp);
      await dst.rename(tmp, f.dst);
      if (spec.to == null && f.src.modified > 0) {
        try {
          await File(longPath(f.dst)).setLastModified(DateTime.fromMillisecondsSinceEpoch(f.src.modified));
        } catch (_) {}
      }
    } catch (_) {
      _bytes -= counted;
      try {
        final t = await dst.stat(tmp);
        if (t != null) await dst.delete(t);
      } catch (_) {}
      rethrow;
    }
  }

  /// Network copies retry, continuing where the last attempt stopped.
  Future<void> _stream(Vfs src, Vfs dst, _File f, String tmp, void Function(int) count, void Function() reset) async {
    final size = await src.sizeOf(f.src);
    for (var attempt = 1;; attempt++) {
      var start = 0;
      if (attempt > 1) {
        reset();
        if (dst.canResume) {
          final t = await dst.stat(tmp);
          if (t != null && size != null && t.size <= size) start = t.size;
        }
        count(start);
      }
      try {
        var got = start;
        await dst.write(
            tmp,
            _metered(src.read(f.src.path, start: start), (n) {
              got += n;
              count(n);
            }),
            start: start,
            length: size == null ? null : size - start);
        if (size != null && got != size) throw VfsException('Got $got of $size bytes');
        return;
      } on _Cancelled {
        rethrow;
      } catch (e) {
        if (_cancel) throw _Cancelled();
        if (attempt >= 4 || (e is VfsException && e.permanent) || e is FileSystemException) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
  }

  Stream<List<int>> _metered(Stream<List<int>> s, void Function(int) count) async* {
    await for (final d in s) {
      if (_pause != null || _cancel) await _gate();
      yield d;
      count(d.length);
    }
  }
}
