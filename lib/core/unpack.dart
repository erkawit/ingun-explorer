import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'transfer.dart';
import 'vfs.dart';

final _kind = RegExp(
    r'\.(zip|zipx|7z|rar|tar|gz|tgz|bz2|tbz2?|xz|txz|zst|tzst|z|taz|lzma|lzh|lha|arj|cab|cpio|wim|iso|r\d\d|z\d\d|(7z|zip|rar|tar)\.\d{3})$',
    caseSensitive: false);

/// A TAR inside a second archive, which is unpacked in one go.
final _tarball = RegExp(r'\.(tar\.(gz|bz2|xz|zst|z|lzma)|tgz|taz|tbz2?|txz|tzst)$', caseSensitive: false);

/// Whether the name is that of an archive that can be unpacked.
bool isArchive(String name) => _kind.hasMatch(name);

final _part = RegExp(r'^(.+)\.part(\d+)\.rar$', caseSensitive: false);
final _number = RegExp(r'^(.+\.(?:7z|zip|rar|tar))\.\d{3}$', caseSensitive: false);
final _old = RegExp(r'^(.+)\.([rz])\d\d$', caseSensitive: false);

/// The archive's name without its endings: what its folder is called.
String archiveStem(String name) {
  var s = _part.firstMatch(name)?[1] ?? _number.firstMatch(name)?[1] ?? name;
  final m = _tarball.firstMatch(s) ?? _kind.firstMatch(s);
  if (m != null) s = s.substring(0, m.start);
  // Android and Windows drop or refuse these at the end of a folder's name.
  s = s.replaceFirst(RegExp(r'[. ]+$'), '');
  return s.isEmpty ? 'Archive' : s;
}

/// The files among [names] that make up one archive with [name], the one to open first.
List<String> archiveParts(String name, Iterable<String> names) {
  bool like(String a, RegExp r) => r.hasMatch(a);
  RegExp whole(String s) => RegExp('^$s\$', caseSensitive: false);
  final List<String> all;
  if (_part.firstMatch(name) case final m?) {
    all = [for (final n in names) if (like(n, whole('${RegExp.escape(m[1]!)}\\.part\\d+\\.rar'))) n];
  } else if (_number.firstMatch(name) case final m?) {
    all = [for (final n in names) if (like(n, whole('${RegExp.escape(m[1]!)}\\.\\d{3}'))) n];
  } else {
    final old = _old.firstMatch(name);
    final x = p.extension(name).toLowerCase();
    if (old == null && x != '.rar' && x != '.zip') return [name];
    final stem = RegExp.escape(old?[1] ?? p.basenameWithoutExtension(name));
    final kind = (old?[2] ?? x[1]).toLowerCase() == 'r' ? r'(rar|r\d\d)' : r'(zip|z\d\d)';
    all = [for (final n in names) if (like(n, whole('$stem\\.$kind'))) n];
  }
  int order(String n) => int.tryParse(_part.firstMatch(n)?[2] ?? '') ?? 0;
  int first(String n) => const {'.rar', '.zip'}.contains(p.extension(n).toLowerCase()) && _part.firstMatch(n) == null ? 0 : 1;
  all.sort((a, b) {
    final c = first(a) != first(b) ? first(a) - first(b) : order(a) - order(b);
    return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
  });
  return all.isEmpty ? [name] : all;
}

enum UnpackProblem {
  /// None was given, or it is not the right one.
  password,
  damaged,
  notArchive,
  unsupported,
  noSpace,
  noMemory,
  other,
}

class UnpackException implements Exception {
  UnpackException(this.problem, [this.detail = '']);
  final UnpackProblem problem;

  /// In 7-Zip's words.
  final String detail;
  @override
  String toString() => detail.isEmpty ? problem.name : detail;
}

class Contents {
  Contents({this.entries = const [], this.files = 0, this.bytes = 0, this.locked = false, this.roots = 0, this.known = true, this.foreignNames = false});

  /// The first ones; there may be more, see [files].
  final List<Entry> entries;
  final int files, bytes;

  /// Some of the files need a password.
  final bool locked;

  /// How many files and folders are not inside another folder.
  final int roots;

  /// False where only unpacking would tell, as in a .tar.gz.
  final bool known;

  /// Names are in an old code page; see [Unpack.decode].
  final bool foreignNames;
}

/// Unpacks archives with 7-Zip, which the Android app carries along.
class Unpack {
  /// Where 7-Zip is; null on systems whose app does not have it.
  static String? program;
  static bool get supported => program != null;

  /// Turns names in an old code page into text. Set by the app, which asks the system.
  static Future<List<String>?> Function(List<List<int>> names)? decode;

  static const shownEntries = 500;

  /// What is in the archive.
  static Future<Contents> look(String path, {String password = ''}) async {
    if (_tarball.hasMatch(path)) return Contents(known: false, bytes: File(path).lengthSync(), roots: 2);
    final c = await _inIsolate(program!, path, password);
    if (!c.foreignNames) return c;
    final names = await _decoded([for (final e in c.entries) e.path]);
    return Contents(
        entries: [for (final e in c.entries) Entry(names[e.path]!, names[e.path]!, e.isDir, e.size, e.modified)],
        files: c.files, bytes: c.bytes, locked: c.locked, roots: c.roots, foreignNames: true);
  }
}

// Outside the class, so that nothing else crosses into the other isolate.
Future<Contents> _inIsolate(String program, String path, String password) => Isolate.run(() => _list(program, path, password));

/// -spd: the archive's own name may have * and ? in it.
List<String> _args(String command, String password) => [command, '-spd', '-sccUTF-8', '-p$password'];

Future<Contents> _list(String program, String path, String password) async {
  final z = await Process.start(program, [..._args('l', password), '-slt', '-ba', path]);
  unawaited(z.stdin.close().catchError((Object _) {}));
  final said = z.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  final entries = <Entry>[], roots = <String>{};
  var files = 0, bytes = 0, locked = false, foreign = false;
  var item = <String, String>{};
  void flush() {
    if (item.isEmpty) return;
    var name = (item['Path'] ?? '').replaceAll(r'\', '/');
    while (name.startsWith('/') || name.startsWith('./') || name.startsWith('../')) {
      name = name.substring(name.indexOf('/') + 1);
    }
    if (name.isEmpty) name = archiveStem(p.basename(path));
    final isDir = item['Folder'] == '+' || (item['Attributes'] ?? '').startsWith('D');
    final size = int.tryParse(item['Size'] ?? '') ?? 0;
    if (!isDir) files++;
    bytes += size;
    locked |= item['Encrypted'] == '+';
    foreign |= _odd.hasMatch(name);
    // Two are enough to know that there are several.
    if (roots.length < 2) roots.add(name.split('/').first);
    if (entries.length < Unpack.shownEntries && !isDir) entries.add(Entry(name, name, isDir, size, 0));
    item = {};
  }

  await for (final line in z.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    if (line.isEmpty) {
      flush();
      continue;
    }
    final i = line.indexOf(' = ');
    if (i > 0) item[line.substring(0, i)] = line.substring(i + 3);
  }
  flush();
  final code = await z.exitCode;
  if (code > 1) {
    final e = _problem(await said);
    // It lists what it found but does not say that a part is missing.
    throw e.detail.isEmpty && files > 0 ? UnpackException(UnpackProblem.damaged) : e;
  }
  return Contents(entries: entries, files: files, bytes: bytes, locked: locked, roots: roots.length, foreignNames: foreign);
}

UnpackException _problem(String said) {
  final lines = [for (final l in said.split('\n')) if (l.trim().isNotEmpty) l.trim()];
  final detail = (lines.where((l) => RegExp(r'^ERRORS?: \S').hasMatch(l)).firstOrNull ?? lines.firstOrNull ?? '').replaceFirst(RegExp(r'^ERRORS?: '), '');
  bool has(String s) => said.contains(s);
  return UnpackException(
      has('Wrong password')
          ? UnpackProblem.password
          : has('No space left') || has('errno=28')
              ? UnpackProblem.noSpace
              : has("Can't allocate") || has('memory')
                  ? UnpackProblem.noMemory
                  : has('Unsupported')
                      ? UnpackProblem.unsupported
                      : has('Unexpected end') || has('CRC Failed') || has('Data Error') || has('Missing volume') || has('Headers Error')
                          ? UnpackProblem.damaged
                          : has('as archive')
                              ? UnpackProblem.notArchive
                              : UnpackProblem.other,
      detail);
}

/// Bytes that 7-Zip could not read as text; see tool/7zip.patch.
final _odd = RegExp('[\uF780-\uF7FF]');

Future<Map<String, String>> _decoded(Iterable<String> names) async {
  final odd = [for (final n in names) if (_odd.hasMatch(n)) n];
  final bytes = [
    // Anything else in such a name is ASCII.
    for (final n in odd) [for (final c in n.codeUnits) c >= 0xF780 && c <= 0xF7FF ? c - 0xF700 : (c < 0x80 ? c : 0x5F)]
  ];
  final to = odd.isEmpty ? null : await Unpack.decode?.call(bytes);
  return {for (final n in names) n: n, for (var i = 0; i < odd.length; i++) odd[i]: to == null || to.length != odd.length ? odd[i].replaceAll(_odd, '_') : to[i]};
}

/// A place for a file or folder where nothing is yet; adds a number if it has to.
String _freePlace(String dir, String name, bool isDir, {String end = ''}) {
  final ext = isDir ? end : p.extension(name), stem = isDir ? name : p.basenameWithoutExtension(name);
  var out = p.join(dir, '$stem$ext');
  for (var i = 2; FileSystemEntity.typeSync(out, followLinks: false) != FileSystemEntityType.notFound; i++) {
    out = p.join(dir, '$stem ($i)$ext');
  }
  return out;
}

/// Unpacks one archive. Everything goes to a hidden folder first and appears
/// at once when it is complete, so nothing half done is ever left behind.
class UnpackJob extends TransferJob {
  UnpackJob(this.archive, String into, this.contents, {this.password = '', this.ownFolder = true, this.keepWaste})
      : super(JobSpec(sources: [Entry(archive, p.basename(archive), false, 0, 0)], from: null, to: null, destDir: into, move: false),
            '${p.basename(archive)} → ${p.basename(into)}');
  final String archive, password;
  final Contents contents;

  /// Several files and folders go into a folder named after the archive.
  final bool ownFolder;

  /// Told of the hidden folder before it is made, and with false once it is gone.
  final Future<void> Function(String path, bool there)? keepWaste;

  /// Why it failed.
  UnpackException? problem;
  final _pids = <int>[];

  void _signal(ProcessSignal s) {
    for (final id in _pids) {
      Process.killPid(id, s);
    }
  }

  @override
  void pause() {
    if (state != JobState.running) return;
    state = JobState.paused;
    speed = 0;
    _signal(ProcessSignal.sigstop);
    onChange?.call();
  }

  @override
  void resume() {
    if (state != JobState.paused) return;
    state = JobState.running;
    _signal(ProcessSignal.sigcont);
    onChange?.call();
  }

  @override
  void cancel() {
    if (state == JobState.queued || !active) return super.cancel();
    state = JobState.cancelled;
    _signal(ProcessSignal.sigkill);
    onChange?.call();
  }

  @override
  Future<void> run() async {
    begin();
    final into = spec.destDir, stem = archiveStem(p.basename(archive));
    final waste = Directory(_freePlace(into, stem, true, end: partSuffix));
    var placed = <String>[];
    Object? error;
    try {
      await keepWaste?.call(waste.path, true);
      await waste.create(recursive: true);
      await _unpack(waste.path);
      if (state != JobState.cancelled) {
        if (contents.foreignNames || !contents.known) await _readableNames(waste);
        placed = await _place(waste, into, stem);
      }
    } catch (e) {
      error = e;
    }
    try {
      if (waste.existsSync()) await waste.delete(recursive: true);
      await keepWaste?.call(waste.path, false);
    } on FileSystemException {
      // Its drive is gone, for example. The next start tries again.
    }
    if (state == JobState.cancelled) return finish(JobResult([], [], false, true));
    if (error != null) problem = error is UnpackException ? error : UnpackException(UnpackProblem.other, describeError(error));
    if (error == null) report(Progress(_total, _total, contents.bytes, contents.bytes, '', false));
    finish(JobResult([for (final x in placed) (archive, x)], [if (problem != null) '$problem'], problem == null, false));
  }

  int get _total => contents.known && contents.files > 0 ? contents.files : 1;

  Future<void> _unpack(String dir) async {
    final port = ReceivePort();
    final done = Completer<void>();
    port.listen((m) {
      switch (m) {
        case int pid:
          _pids.add(pid);
          // Pressed while it was starting.
          if (state == JobState.cancelled) Process.killPid(pid, ProcessSignal.sigkill);
          if (state == JobState.paused) Process.killPid(pid, ProcessSignal.sigstop);
        case (int percent, int files):
          report(Progress(contents.known ? files.clamp(0, _total) : 0, _total, contents.bytes * percent ~/ 100, contents.bytes, '', false));
        case UnpackException e:
          if (!done.isCompleted) done.completeError(e);
        case true:
          if (!done.isCompleted) done.complete();
        case List<dynamic> e:
          if (!done.isCompleted) done.completeError(UnpackException(UnpackProblem.other, '${e.first}'));
      }
    });
    try {
      await Isolate.spawn(_extract, (port.sendPort, Unpack.program!, archive, dir, password), onError: port.sendPort, debugName: 'unpack');
      await done.future;
    } finally {
      _pids.clear();
      port.close();
    }
  }

  static Future<void> _readableNames(Directory dir) async {
    final all = [for (final e in dir.listSync(recursive: true, followLinks: false)) if (_odd.hasMatch(p.basename(e.path))) e];
    // The deepest first, so that the paths of the others stay true.
    all.sort((a, b) => p.split(b.path).length - p.split(a.path).length);
    final to = await _decoded({for (final e in all) p.basename(e.path)});
    for (final e in all) {
      final name = to[p.basename(e.path)]!.replaceAll(RegExp(r'[/\x00-\x1f]'), '_');
      await e.rename(_freePlace(p.dirname(e.path), name, e is Directory));
    }
  }

  Future<List<String>> _place(Directory from, String into, String stem) async {
    final all = from.listSync(followLinks: false);
    if (all.length > 1 && ownFolder) {
      final to = _freePlace(into, stem, true);
      await from.rename(to);
      return [to];
    }
    final out = <String>[];
    for (final e in all) {
      final to = _freePlace(into, p.basename(e.path), e is Directory);
      await e.rename(to);
      out.add(to);
    }
    return out;
  }
}

Future<void> _extract((SendPort, String, String, String, String) a) async {
  final (out, program, archive, dir, password) = a;
  final said = StringBuffer();
  final running = <Process>[];
  var last = -1;

  /// Progress and errors come mixed; progress erases itself with backspaces.
  Future<void> hear(Stream<List<int>> s) => s.transform(const Utf8Decoder(allowMalformed: true)).forEach((text) {
        for (final line in text.split(RegExp(r'[\b\r\n]+'))) {
          final m = RegExp(r'^\s*(\d+)%(?:\s+(\d+))?').firstMatch(line);
          if (m != null) {
            final percent = int.parse(m[1]!);
            if (percent != last) out.send((last = percent, int.parse(m[2] ?? '0')));
          } else if (line.trim().isNotEmpty && !RegExp(r'^\s*\d+M Scan').hasMatch(line)) {
            if (said.length < 20000) said.writeln(line);
            // It would go on through all the other files, which need the same one.
            if (line.contains('Wrong password')) {
              for (final z in running) {
                z.kill(ProcessSignal.sigkill);
              }
            }
          }
        }
      });
  Future<Process> start(List<String> args) async {
    // Inside the folder rather than with -o, where a * in the name means something else.
    final z = await Process.start(program, args, workingDirectory: dir);
    running.add(z);
    out.send(z.pid);
    return z;
  }

  // Links could lead out of the folder, and shared storage has none (-snl-, -snh-).
  // Two files whose names differ only in case both stay (-aou).
  final put = ['-y', '-aou', '-snl-', '-snh-', '-bso0', '-bse2'];
  final List<int> codes;
  if (_tarball.hasMatch(archive)) {
    final outer = await start([..._args('x', password), '-so', '-bse2', '-bsp2', archive]);
    final inner = await start(['x', '-si', '-ttar', '-sccUTF-8', '-bsp0', ...put]);
    unawaited(outer.stdin.close().catchError((Object _) {}));
    final heard = [hear(outer.stderr), hear(inner.stderr), inner.stdout.drain<void>()];
    try {
      await outer.stdout.pipe(inner.stdin);
    } catch (_) {
      // The inner one stopped early; its exit code tells.
    }
    codes = [await outer.exitCode, await inner.exitCode];
    await Future.wait(heard);
  } else {
    final z = await start([..._args('x', password), '-bsp1', ...put, archive]);
    unawaited(z.stdin.close().catchError((Object _) {}));
    final heard = [hear(z.stdout), hear(z.stderr)];
    codes = [await z.exitCode];
    await Future.wait(heard);
  }
  // 1 is a warning. Killed ones have a negative code.
  out.send(codes.every((c) => c == 0 || c == 1) ? true : _problem('$said'));
}

/// Removes what a run that was cut short left behind.
class UnpackWaste {
  UnpackWaste(String dataDir) : _file = File(p.join(dataDir, 'unpacking'));
  final File _file;

  List<String> _lines() => _file.existsSync() ? _file.readAsLinesSync() : [];

  Future<void> keep(String path, bool there) async {
    final line = '$pid\t$path';
    final all = [..._lines().where((l) => l != line), if (there) line];
    await _file.writeAsString(all.map((l) => '$l\n').join(), flush: true);
  }

  Future<void> clear() async {
    for (final l in _lines()) {
      final i = l.indexOf('\t');
      // Another window of this app is still at it.
      if (i < 0 || l.substring(0, i) == '$pid') continue;
      final d = Directory(l.substring(i + 1));
      if (d.path.endsWith(partSuffix) && d.existsSync()) await d.delete(recursive: true);
      if (!d.existsSync()) await _file.writeAsString(_lines().where((x) => x != l).map((x) => '$x\n').join(), flush: true);
    }
  }
}
