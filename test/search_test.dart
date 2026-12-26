import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/index/names.dart';
import 'package:ingun_explorer/core/index/query.dart';
import 'package:ingun_explorer/core/natural.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/search.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:path/path.dart' as p;

Future<void> noPause() async {}

void main() {
  late Directory tmp;
  String at(String a, [String? b, String? c]) => p.join(tmp.path, 'disk', a, b, c);
  File make(String path, [int size = 1]) => File(at(path))
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(size, 120));

  setUp(() {
    tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync());
    Directory(p.join(tmp.path, 'disk')).createSync();
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a folder that was being watched.
    }
  });

  group('names', () {
    final ix = NameIndex();
    const day = 86400;
    final now = DateTime(2026, 12, 24, 12), today = now.millisecondsSinceEpoch ~/ 1000;
    final root = ix.add(r'C:\', -1, true);
    final docs = ix.add('Work', root, true, time: today);
    final y26 = ix.add('2026', docs, true, time: today);
    ix.add('Report 10.PDF', y26, false, size: 5 << 20, time: today);
    ix.add('Report 9.pdf', y26, false, size: 100, time: today - 3 * day);
    ix.add('รายงานประชุม.docx', docs, false, size: 3 << 30, time: today - 400 * day);
    final other = ix.add('Homework', root, true);
    ix.add('my report draft.txt', other, false, size: 20, time: today - 40 * day);
    ix.add('Überblick.txt', other, false);
    ix.add('photo1.jpg', other, false, size: 2 << 20);

    List<String> q(String s, {Set<String>? types, String? under, Kind? only}) {
      final query = Query(s, types: types, only: only, now: now);
      return [for (final i in ix.byName(ix.match(query, under: under == null ? -1 : ix.find(under, anyCase: true, separator: r'\')), query).$1) ix.name(i)];
    }

    test('words', () {
      expect(q('report'), ['Report 9.pdf', 'Report 10.PDF', 'my report draft.txt']);
      expect(q('10 rep'), ['Report 10.PDF']);
      expect(q('รายงาน'), ['รายงานประชุม.docx']);
      expect(q('"my report"'), ['my report draft.txt']);
      expect(q('"report my"'), isEmpty);
      expect(q('überblick'), ['Überblick.txt']);
      expect(q('photo|draft'), ['photo1.jpg', 'my report draft.txt']);
      expect(q('report !draft'), ['Report 9.pdf', 'Report 10.PDF']);
      expect(q('nothing like this'), isEmpty);
      expect(q('o'), hasLength(7));
      expect(q(''), isEmpty);
      expect(q('!'), isEmpty);
    });
    test('patterns and types', () {
      expect(q('*.pdf'), ['Report 9.pdf', 'Report 10.PDF']);
      expect(q('photo?.jpg'), ['photo1.jpg']);
      expect(q('rep*0.*'), ['Report 10.PDF']);
      expect(q('ext:docx;txt').length, 3);
      expect(q('report', types: {'txt'}), ['my report draft.txt']);
      expect(q('work', only: Kind.folder), ['Work', 'Homework']);
      expect(q('folder:work'), ['Work', 'Homework']);
      expect(q('file:'), hasLength(6));
    });
    test('size and date', () {
      expect(q('size:>1mb'), ['photo1.jpg', 'Report 10.PDF', 'รายงานประชุม.docx']);
      expect(q('size:1mb..3mb'), ['photo1.jpg']);
      expect(q('size:<50 draft'), ['my report draft.txt']);
      expect(q('size:'), isEmpty);
      expect(q('file: date:today'), ['Report 10.PDF']);
      expect(q('file: date:week'), ['Report 9.pdf', 'Report 10.PDF']);
      expect(q('date:2025'), ['รายงานประชุม.docx']);
      expect(q('date:2568'), ['รายงานประชุม.docx']);
      expect(q('date:>2026-12-24 report'), ['Report 10.PDF']);
    });
    test('paths', () {
      expect(q(r'work\2026\'), ['Report 9.pdf', 'Report 10.PDF']);
      expect(q('work/20'), ['2026', 'Report 9.pdf', 'Report 10.PDF']);
      expect(q(r'c:\work\ report'), ['Report 9.pdf', 'Report 10.PDF']);
      expect(q(r'c:\photo'), isEmpty);
      expect(q('report', under: r'c:\homework'), ['my report draft.txt']);
      expect(ix.path(3, r'\'), r'C:\Work\2026\Report 10.PDF');
      final phone = NameIndex()..add('/storage/emulated/0', -1, true);
      phone.add('a.jpg', phone.add('DCIM', 0, true), false);
      expect(phone.match(Query('/storage/emulated/0/dcim/')), [2]);
      expect(phone.match(Query('0/dcim/a')), [2]);
      expect(phone.match(Query('/dcim/')), [2]);
      expect(phone.find('/storage/emulated/0/DCIM', separator: '/'), 1);
    });
    test('order', () async {
      expect(ix.byName(Uint32List.fromList([1, 3, 4])).$1, [4, 3, 1]);
      expect(NameIndex.byValue(ix.match(Query('file:')), ix.rawSize).first, 5);
      final r = Random(1), big = NameIndex()..add('/', -1, true);
      final names = [for (var i = 0; i < 30000; i++) '${['a', 'B', 'ก', 'file ', ''][r.nextInt(5)]}${r.nextInt(3000)}${['', '.txt', 'x'][r.nextInt(3)]}'];
      for (final n in names.take(20000)) {
        big.add(n, 0, false);
      }
      await big.settle(noPause);
      for (final n in names.skip(20000)) {
        big.add(n, 0, false);
      }
      void check(List<int> rows) {
        for (var i = 1; i < rows.length; i++) {
          if (naturalCompare(big.name(rows[i - 1]).toLowerCase(), big.name(rows[i]).toLowerCase()) > 0) fail('${big.name(rows[i - 1])} before ${big.name(rows[i])}');
        }
      }

      final half = big.match(Query('file: a|1'));
      final a = big.byName(half).$1;
      expect({...a}, {...half});
      check(a);
      await big.settle(noPause);
      expect(big.byName(half).$1, a);
    });
  });

  test('a list on disk comes back the same, a damaged one is left alone', () async {
    final ix = NameIndex()..add('/', -1, true);
    final d = ix.add('d', 0, true);
    for (var i = 0; i < 9000; i++) {
      ix.add('n$i', i.isEven ? d : 0, false, size: i, time: i);
    }
    await ix.settle(noPause);
    final file = p.join(tmp.path, 'x.idx');
    ix.save(file);
    final back = NameIndex.load(file)!;
    final row = back.match(Query('n8998')).single;
    expect((back.path(row, '/'), back.size(row), back.time(row)), ('/d/n8998', 8998, 8998));
    expect(back.byName(back.match(Query('n'))).$1, ix.byName(ix.match(Query('n'))).$1);
    final b = File(file).readAsBytesSync();
    final r = Random(2);
    for (var i = 0; i < 60; i++) {
      final x = [...b];
      for (var k = 0; k < 20; k++) {
        x[r.nextInt(i.isEven ? 9002 * 8 : x.length)] = r.nextInt(256);
      }
      File(file).writeAsBytesSync(x);
      final y = NameIndex.load(file);
      if (y != null) y.byName(y.match(Query('n')));
    }
    File(file).writeAsBytesSync([1, 2, 3]);
    expect(NameIndex.load(file), isNull);
  });

  group('service', () {
    late SearchService s;
    Future<void> scanned() async {
      for (var i = 0; i < 400 && !(s.ready && !s.building); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    Future<List<String>> names(String q) async => [for (final h in (await s.query(Ask(q))).first) h.name];

    /// Waits until [q] finds [want].
    Future<void> finds(String q, List<String> want) async {
      var got = <String>[];
      for (var i = 0; i < 160; i++) {
        got = await names(q);
        if (got.length == want.length) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(got, want);
    }

    Future<void> begin() async {
      s = SearchService();
      await s.start([p.join(tmp.path, 'disk')], p.join(tmp.path, 'names'));
      await scanned();
    }

    tearDown(() => s.stop());

    test('finds, sorts and pages', () async {
      for (var i = 0; i < 250; i++) {
        make('many/item $i.txt', 1 + i);
      }
      make('deep/er/one more item.txt');
      await begin();
      final f = await s.query(const Ask('item'));
      expect(f.total, 251);
      expect(f.first, hasLength(100));
      expect(f.first[10].name, 'item 10.txt');
      expect(f.first[10].path, at('many', 'item 10.txt'));
      final last = await s.more(f, 200);
      expect(last, hasLength(51));
      expect(last.last.name, 'one more item.txt');
      expect((await s.query(const Ask('item', order: Order.largest))).first.first.size, 250);
      expect((await s.query(Ask('item', under: at('deep')))).total, 1);
      expect(await s.more(f, 100), isEmpty);
    });

    test('new, renamed, moved and deleted files', () async {
      make('a/old.txt');
      make('a/sub/inside.txt');
      await begin();
      s.touched(make('a/fresh.txt').path);
      await finds('fresh', ['fresh.txt']);
      Directory(at('a', 'sub')).renameSync(at('a', 'other'));
      s.touched(at('a', 'sub'));
      await finds('other/inside', ['inside.txt']);
      await finds('sub', []);
      make('new/x/y/deepest.txt');
      s.touched(at('new', 'x', 'y'));
      await finds('deepest', ['deepest.txt']);
      Directory(at('a')).deleteSync(recursive: true);
      s.touched(at('a'));
      await finds('.txt', ['deepest.txt']);
    });

    test('what changed while the app was closed', () async {
      make('stays.txt');
      make('goes.txt');
      await begin();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      s.stop();
      make('box/comes.txt');
      File(at('goes.txt')).deleteSync();
      await begin();
      // The list of last time at once, the news once someone searches.
      expect(await names('stays'), ['stays.txt']);
      s.refresh();
      await finds('comes', ['comes.txt']);
      await finds('goes', []);
    });

    test('a drive that is gone, and one that cannot be read', () async {
      make('usb.txt');
      await begin();
      s.drives([]);
      await finds('usb', []);
      s.drives([p.join(tmp.path, 'disk'), p.join(tmp.path, 'nowhere')]);
      await finds('usb', ['usb.txt']);
      for (var i = 0; i < 100 && s.building; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(s.building, isFalse);
    });

    test('a server is read once it is opened, and forgotten on request', () async {
      make('mine.txt');
      final far = Directory(p.join(tmp.path, 'far', 'Box', 'Deep'))..createSync(recursive: true);
      File(p.join(far.path, 'distant mine.txt')).writeAsStringSync('12345');
      final server = PeerServer(root: p.join(tmp.path, 'far'), code: 'ABCD2345', deviceName: 't', port: 0);
      await server.start(announce: false);
      addTearDown(server.stop);
      await begin();
      final c = ConnSpec(id: 'nas', kind: ConnKind.peer, host: '127.0.0.1', port: server.port, password: 'ABCD2345');
      s.server(c);
      await finds('distant', []);
      s.server(c, visit: true);
      await finds('mine', ['mine.txt', 'distant mine.txt']);
      final h = (await s.query(const Ask('distant'))).first.single;
      expect((h.path, h.conn, h.size, h.local), ('/Box/Deep/distant mine.txt', 'nas', 5, false));
      expect((await s.query(const Ask('mine', under: '/Box', conn: 'nas'))).total, 1);
      File(p.join(far.path, 'second.txt')).writeAsStringSync('');
      s.touched('/Box/Deep/second.txt', 'nas');
      await finds('second', ['second.txt']);
      // Known without being asked again after the next start.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      s.stop();
      await begin();
      s.server(c);
      await finds('distant', ['distant mine.txt']);
      s.leave('nas', forget: true);
      await finds('distant', []);
    });

    test('a server that does not answer', () async {
      make('mine.txt');
      await begin();
      final c = ConnSpec(id: 'c1', kind: ConnKind.ftp, host: '127.0.0.1', port: 9);
      s.server(c, visit: true);
      await finds('mine', ['mine.txt']);
      s.leave('c1', forget: true);
      expect(s.building, isFalse);
    });
  });
}
