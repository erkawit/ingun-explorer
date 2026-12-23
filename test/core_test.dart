import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/ftp.dart';
import 'package:ingun_explorer/core/device_id.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/mark.dart';
import 'package:ingun_explorer/core/natural.dart';
import 'package:ingun_explorer/core/rename.dart';
import 'package:ingun_explorer/core/search.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/trash.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/preview.dart';
import 'package:path/path.dart' as p;

Entry f(String name) => Entry('/d/$name', name, false, 1, DateTime(2026, 3, 4).millisecondsSinceEpoch);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() async {
    // The real path: macOS and some Windows machines reach temp through a link.
    tmp = Directory((await Directory.systemTemp.createTemp('ingun')).resolveSymbolicLinksSync());
    Trash.volumes = [tmp.path];
    // Tests run without the Mac app around them, so its Trash is a plain folder here.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      if (c.method != 'trash') return null;
      return [
        for (final x in ((c.arguments as Map)['paths'] as List).cast<String>())
          () {
            final to = p.join(tmp.createTempSync('bin').path, p.basename(x));
            return (FileSystemEntity.isDirectorySync(x) ? Directory(x).renameSync(to) : File(x).renameSync(to)).path;
          }()
      ];
    });
    app = AppState(tmp.path);
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    // Undo reports trouble as a message; show it beside a failed test.
    app.messages.stream.listen((m) => printOnFailure('said: $m'));
  });
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });
  String at(String a, [String? b, String? c]) => p.joinAll([tmp.path, a, ?b, ?c]);
  Future<Entry> make(String rel, [String text = 'x']) async {
    final x = File(at(rel));
    await x.parent.create(recursive: true);
    await x.writeAsString(text);
    return (await LocalVfs().stat(x.path))!;
  }

  test('every language has every text and its placeholders', () {
    final en = strings['en']!;
    for (final l in languageNames.keys) {
      expect(strings[l]!.keys.toSet(), en.keys.toSet(), reason: l);
      for (final k in en.keys) {
        for (final m in ['{0}', '{1}', '{name}', '{nnn}', '{date}']) {
          expect(strings[l]![k]!.contains(m), en[k]!.contains(m), reason: '$l $k $m');
        }
      }
    }
  });

  test('natural order', () {
    final l = ['file 10', 'File 3', 'file 1', 'file 02', 'ก', 'a'];
    l.sort(naturalCompare);
    expect(l, ['a', 'file 1', 'file 02', 'File 3', 'file 10', 'ก']);
  });

  test('FTP listings', () {
    final now = DateTime(2026, 1, 5);
    final a = FtpVfs.parseList('-rw-r--r--   1 u g  1234 Dec 31 23:59 my file.txt', '/x', now)!;
    expect((a.path, a.size, a.isDir), ('/x/my file.txt', 1234, false));
    expect(DateTime.fromMillisecondsSinceEpoch(a.modified), DateTime(2025, 12, 31, 23, 59));
    expect(FtpVfs.parseList('drwxr-xr-x 2 u g 4096 Mar  3  2024 เอกสาร', '/', now)!.isDir, isTrue);
    final w = FtpVfs.parseList('03-04-26  01:05PM       <DIR>          Program Files', '/', now)!;
    expect((w.name, w.isDir, DateTime.fromMillisecondsSinceEpoch(w.modified).hour), ('Program Files', true, 13));
    final m = FtpVfs.parseMlsd('type=file;size=7;modify=20260102030405; a b', '/x')!;
    expect((m.name, m.size), ('a b', 7));
    expect(FtpVfs.parseMlsd('type=cdir;; .', '/'), isNull);
  });

  test('batch rename rules', () {
    final l = [f('IMG_1.jpg'), f('IMG_2.jpg')];
    expect(RenameRule(find: 'IMG_', replace: 'ทริป ').apply(l), ['ทริป 1.jpg', 'ทริป 2.jpg']);
    expect(RenameRule(pattern: '{date} {nnn}', start: 9).apply(l), ['2026-03-04 009.jpg', '2026-03-04 010.jpg']);
    expect(RenameRule(find: r'(\w+)_(\d)', replace: r'$2-$1', regex: true, letters: LetterCase.lower).apply(l), ['1-img.jpg', '2-img.jpg']);
    expect(RenameRule(find: r'$1').apply(l), ['IMG_1.jpg', 'IMG_2.jpg']);
    for (final bad in ['a:b', 'con', 'NUL.txt', 'x.', '..', 'a/b', '']) {
      expect(validName(bad, windows: true), isFalse, reason: bad);
    }
    expect(validName('รายงาน (1).pdf', windows: true), isTrue);
  });

  test('swapping names, undo and redo', () async {
    final a = await make('a', 'A'), b = await make('b', 'B');
    final x = app.pane..path = tmp.path;
    expect(await app.rename(x, [(a.path, b.path), (b.path, a.path)]), isTrue);
    expect(File(a.path).readAsStringSync(), 'B');
    await app.undo();
    expect(File(a.path).readAsStringSync(), 'A');
    await app.redo();
    expect(File(a.path).readAsStringSync(), 'B');
    await make('c');
    expect(await app.rename(x, [(a.path, at('c'))]), isFalse);
    expect(File(a.path).existsSync(), isTrue);
  });

  test('copy, move and delete can be undone', () async {
    await make('src/sub/f.txt', 'hello');
    await Directory(at('dst')).create();
    final d = (await LocalVfs().stat(at('src')))!;
    await app.transfer([d], null, null, at('dst'), move: false);
    expect(File(at('dst', 'src', 'sub/f.txt')).readAsStringSync(), 'hello');
    await app.undo();
    expect(Directory(at('dst', 'src')).existsSync(), isFalse);
    expect(File(at('src', 'sub', 'f.txt')).existsSync(), isTrue);
    await app.redo();
    expect(File(at('dst', 'src', 'sub/f.txt')).readAsStringSync(), 'hello');
    await app.undo();

    await app.transfer([d], null, null, at('dst'), move: true);
    expect(Directory(at('src')).existsSync(), isFalse);
    await app.undo();
    expect(File(at('src', 'sub', 'f.txt')).existsSync(), isTrue);
    expect(Directory(at('dst', 'src')).existsSync(), isFalse);

    final x = app.pane..path = tmp.path;
    await app.delete(x, [d]);
    expect(Directory(at('src')).existsSync(), isFalse);
    await app.undo();
    expect(File(at('src', 'sub', 'f.txt')).readAsStringSync(), 'hello');
    await app.redo();
    expect(Directory(at('src')).existsSync(), isFalse);
  });

  test('conflicts: skip keeps, replace overwrites, keep both numbers', () async {
    final s = await make('s/a.txt', 'new');
    await make('d/a.txt', 'old');
    Future<JobResult> go(Conflict c) => app.transfer([s], null, null, at('d'), move: false, conflict: c);
    await go(Conflict.skip);
    expect(File(at('d', 'a.txt')).readAsStringSync(), 'old');
    await go(Conflict.keepBoth);
    expect(File(at('d', 'a (2).txt')).readAsStringSync(), 'new');
    final n = app.nextUndo;
    await go(Conflict.replace);
    expect(File(at('d', 'a.txt')).readAsStringSync(), 'new');
    // What was replaced is gone, so nothing pretends it can be undone.
    expect(app.nextUndo, same(n));
    final into = await app.transfer([(await LocalVfs().stat(at('s')))!], null, null, at('s'), move: false);
    expect(into.errors, isNotEmpty);
  });

  test('links stay links and nothing they point to is touched', () async {
    await make('out/keep.txt', 'keep');
    await make('app/Versions/A/lib', 'code');
    await Link(at('app/Versions/Current')).create('A');
    await Link(at('app/lib')).create('Versions/Current/lib');
    await Link(at('app/out')).create(at('out'));
    await Directory(at('to')).create();
    final a = (await LocalVfs().stat(at('app')))!;
    var r = await app.transfer([a], null, null, at('to'), move: false);
    expect(r.errors, isEmpty);
    expect(Link(at('to', 'app/lib')).targetSync(), 'Versions/Current/lib');
    expect(Link(at('to', 'app/Versions/Current')).targetSync(), 'A');
    expect(File(at('to', 'app/lib')).readAsStringSync(), 'code');
    expect(Link(at('to', 'app/out')).targetSync(), at('out'));
    r = await app.transfer([a], null, null, at('to'), move: false, conflict: Conflict.replace);
    expect(r.errors, isEmpty);
    expect(File(at('out/keep.txt')).readAsStringSync(), 'keep');
  }, skip: Platform.isWindows);

  test('cancelling leaves no partial files', () async {
    final big = File(at('big'));
    final raf = await big.open(mode: FileMode.write);
    await raf.truncate(3 * 1024 * 1024 * 1024);
    await raf.close();
    await Directory(at('d')).create();
    final job = TransferJob(JobSpec(sources: [(await LocalVfs().stat(big.path))!], from: null, to: null, destDir: at('d'), move: true), 'x');
    final run = job.run();
    while (job.progress.bytes == 0 && !job.done.isCompleted) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // Moves on one drive are renames and may finish first.
    job.cancel();
    await run;
    expect(big.existsSync() || File(at('d', 'big')).existsSync(), isTrue);

    final job2 = TransferJob(JobSpec(sources: [(await LocalVfs().stat(big.existsSync() ? big.path : at('d', 'big')))!], from: null, to: null, destDir: (Directory(at('e'))..createSync()).path, move: false), 'x');
    final run2 = job2.run();
    while (job2.progress.bytes == 0 && !job2.done.isCompleted) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    job2.cancel();
    await run2;
    if (Platform.isMacOS && job2.state == JobState.done) {
      // A Mac copies within one drive at once, so there was nothing left to cancel.
      expect(File(at('e', 'big')).lengthSync(), 3 * 1024 * 1024 * 1024);
      return;
    }
    expect(job2.state, JobState.cancelled);
    expect(Directory(at('e')).listSync(), isEmpty);
  });

  test('search answers while the first scan runs, and lists new files once', () async {
    await make('top.txt');
    // Enough folders for the scan to pause and answer in between.
    for (var i = 0; i < 6000; i++) {
      Directory(at('deep', '$i')).createSync(recursive: true);
    }
    await make('deep/7/other.txt');
    final s = SearchService();
    await s.start([tmp.path], at('names.idx'));
    var sawDuringScan = false;
    for (var i = 0; i < 400 && !(s.ready && !s.building); i++) {
      final h = await s.search('top');
      if (s.building && h.isNotEmpty) sawDuringScan = true;
      s.added((await make('late.txt')).path, false);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(sawDuringScan, isTrue);
    expect(await s.search('late'), hasLength(1));
    expect(await s.search('other'), hasLength(1));
    s.stop();
  });

  test('name index', () async {
    final ix = NameIndex();
    final r = ix.add(tmp.path, -1, true);
    final docs = ix.add('Docs', r, true);
    ix.add('Report 2026.PDF', docs, false);
    ix.add('รายงานประชุม.docx', docs, false);
    final other = ix.add('other', r, true);
    ix.add('my report.txt', other, false);
    List<String> q(String s, {int under = -1}) => [for (final i in ix.search(s, under: under)) ix.name(i)];
    expect(q('report'), ['Report 2026.PDF', 'my report.txt']);
    expect(q('2026 rep'), ['Report 2026.PDF']);
    expect(q('รายงาน'), ['รายงานประชุม.docx']);
    expect(q('*.pdf'), ['Report 2026.PDF']);
    expect(q('report', under: ix.find(p.join(tmp.path, 'other'))), ['my report.txt']);
    expect(ix.path(2), p.join(tmp.path, 'Docs', 'Report 2026.PDF'));
    final fresh = p.join(tmp.path, 'Docs', 'fresh.txt'), deep = p.join(tmp.path, 'Docs', 'New', 'In', 'deep.txt');
    ix.insertAll({fresh: false});
    final before = ix.count;
    ix.insertAll({deep: false, p.dirname(deep): true, fresh: false, p.dirname(p.dirname(deep)): true, p.join(tmp.path, 'Nowhere', 'x'): false});
    expect(ix.count, before + 3);
    expect(ix.path(ix.search('deep.txt').single), deep);
    expect(q('fresh'), ['fresh.txt']);
    ix.save(at('ix'));
    final back = NameIndex.load(at('ix'))!;
    expect(back.path(back.search('fresh').single), p.join(tmp.path, 'Docs', 'fresh.txt'));
    File(at('ix')).writeAsBytesSync([1, 2, 3]);
    expect(NameIndex.load(at('ix')), isNull);
  });

  test('searching a million names stays quick', () {
    final ix = NameIndex();
    final r = ix.add('/', -1, true);
    for (var i = 0; i < 1000000; i++) {
      ix.add('document number $i.txt', r, false);
    }
    final w = Stopwatch()..start();
    expect(ix.search('999999').single, 1000000);
    // ignore: avoid_print
    print('1M names searched in ${w.elapsedMilliseconds} ms (debug build)');
    expect(w.elapsedMilliseconds, lessThan(3000));
  });

  test('recycle bin records', () {
    final b = BytesBuilder();
    void i64(int v) => b.add((ByteData(8)..setInt64(0, v, Endian.little)).buffer.asUint8List());
    const name = r'C:\งาน\a.txt';
    i64(2);
    i64(5);
    i64((DateTime.utc(2026).millisecondsSinceEpoch + 11644473600000) * 10000);
    b.add((ByteData(4)..setInt32(0, name.length + 1, Endian.little)).buffer.asUint8List());
    b.add(Uint16List.fromList([...name.codeUnits, 0]).buffer.asUint8List());
    final t = Trash.parseInfo(b.takeBytes(), p.join('bin', r'$IABC.txt'))!;
    expect(t.original, name);
    expect(p.basename(t.stored), r'$RABC.txt');
    expect(t.when, DateTime.utc(2026).millisecondsSinceEpoch);
  });

  test('files from another device carry a mark, on the systems that check it', () async {
    final dir = await Directory.systemTemp.createTemp('ingun');
    addTearDown(() => dir.delete(recursive: true));
    final f = await File(p.join(dir.path, 'a.txt')).writeAsString('x');
    markForeign(f.path);
    expect(await f.readAsString(), 'x');
    if (Platform.isWindows) expect(File('${f.path}:Zone.Identifier').readAsStringSync(), contains('ZoneId=3'));
    if (Platform.isMacOS) expect(Process.runSync('xattr', ['-p', 'com.apple.quarantine', f.path]).stdout, startsWith('0081;'));
    final moved = await f.rename(p.join(dir.path, 'b.txt'));
    if (Platform.isWindows) expect(File('${moved.path}:Zone.Identifier').existsSync(), isTrue);
  });

  test('text in several encodings', () {
    expect(decodeText(Uint8List.fromList([0xFF, 0xFE, 0x01, 0x0E])), 'ก');
    expect(decodeText(Uint8List.fromList([0xA1, 0x41])), 'กA');
    expect(decodeText(Uint8List.fromList([0xE0, 0xB8, 0x81, 0xE0, 0xB8])), 'ก');
  });

  test('names from another device stay inside the chosen folder', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final dir = await Directory.systemTemp.createTemp('ingun');
    addTearDown(() => dir.delete(recursive: true));
    final into = await Directory(p.join(dir.path, 'a', 'into')).create(recursive: true);
    final victim = await File(p.join(dir.path, 'victim.txt')).writeAsString('mine');
    final bad = [
      '../up.txt', '../../victim.txt', victim.path, '..', '.', '', 'x/y.txt', 'nul\u0000.txt',
      if (Platform.isWindows) ...[r'..\up.txt', r'..\..\victim.txt', r'C:\up.txt', 'C:up.txt', 'a.txt:stream', 'con', 'nul.txt'],
    ];
    final id = DeviceId.create();
    final server = await HttpServer.bindSecure('127.0.0.1', 0, id.context);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      final at = r.uri.queryParameters['path'] ?? '/';
      r.response.write(r.uri.path != '/list'
          ? 'evil'
          : jsonEncode(at == '/top'
              ? [
                  for (final b in bad) ...[[b, 0, 4, 0, 0], [b, 1, 0, 0, 0]],
                  ['good.txt', 0, 4, 0, 0],
                ]
              : []));
      await r.response.close();
    });
    final from = ConnSpec(id: 'x', kind: ConnKind.peer, host: '127.0.0.1', port: server.port, password: 'ABCD2345', fingerprint: id.fingerprint);
    Future<JobResult> go(List<Entry> e, {List<String>? names}) =>
        CopyEngine(JobSpec(sources: e, from: from, to: null, destDir: into.path, move: false, conflict: Conflict.replace, names: names), (_) {}).run();

    var r = await go([const Entry('/top', 'top', true, 0, 0)]);
    expect(r.errors.length, bad.length * 2);
    r = await go([for (final b in bad) Entry('/f', b, false, 4, 0), for (final b in bad) Entry('/d', b, true, 0, 0)]);
    expect(r.errors.length, bad.length * 2);
    r = await go([const Entry('/f', 'f', false, 4, 0)], names: ['../up.txt']);
    expect(r.errors, hasLength(1));

    expect(await victim.readAsString(), 'mine');
    final all = dir.listSync(recursive: true).whereType<File>().map((f) => p.relative(f.path, from: dir.path)).toSet();
    expect(all, {'victim.txt', p.join('a', 'into', 'top', 'good.txt')});
  });

  test('a Windows drive without a bin is known as one', () {
    expect(Trash.has(Directory.systemTemp.path), isTrue);
    expect(Trash.has(r'\\localhost\C$\Users'), isFalse);
  }, skip: !Platform.isWindows);

  test('settings follow the app when iOS moves its folder', () {
    const a = '/var/mobile/Containers/Data/Application/AAAA', b = '/var/mobile/Containers/Data/Application/BBBB';
    const other = '/private/var/mobile/Containers/Shared/AppGroup/CCCC/File Provider Storage/x';
    expect(AppState.moved('{"p":"$a/Documents/x","q":"/private$a/Documents","r":"$other"}', '$a/Library/Application Support', '$b/Library/Application Support'),
        '{"p":"$b/Documents/x","q":"/private$b/Documents","r":"$other"}');
  });

  test('the trash follows its folder', () async {
    if (Platform.isWindows || Platform.isMacOS) return;
    final a = Directory(p.join(tmp.path, 'a'))..createSync();
    File(p.join(a.path, 'x.txt')).writeAsStringSync('x');
    Trash.volumes = [a.path];
    await Trash.put([p.join(a.path, 'x.txt')]);
    final b = a.renameSync(p.join(tmp.path, 'b')).path;
    Trash.volumes = [b];
    final t = (await Trash.list()).single;
    expect(t.original, p.join(b, 'x.txt'));
    await Trash.restore(t);
    expect(File(p.join(b, 'x.txt')).readAsStringSync(), 'x');
  });
}
