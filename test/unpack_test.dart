import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/unpack.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/unpack_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Made by `tool/build_7zip.sh host DIR`: DIR/7zz.
final sevenZip = Platform.environment['SEVENZIP'];
final needs = sevenZip == null ? 'SEVENZIP is not set' : false;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, out;
  String at(String name) => p.join(tmp.path, name);
  String data(String name) => p.absolute('test/data/archives/$name');

  /// Paths below [d], sorted; folders end with a slash.
  List<String> tree(Directory d) =>
      [for (final e in d.listSync(recursive: true, followLinks: false)) p.relative(e.path, from: d.path) + (e is Directory ? '/' : '')]..sort();

  void pack(String name, [List<String> options = const [], List<String> what = const ['src']]) {
    final r = Process.runSync(sevenZip!, ['a', '-y', ...options, at(name), ...what], workingDirectory: tmp.path);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
  }

  Future<UnpackJob> unpack(String archive, {String password = '', bool ownFolder = true}) async {
    final c = await Unpack.look(archive, password: password);
    return app.unpack(archive, out.path, c, password: password, ownFolder: ownFolder);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    Directory(at('src/ย่อย')).createSync(recursive: true);
    out = Directory(at('out dir'))..createSync();
    File(at('src/a.txt')).writeAsStringSync('hello');
    File(at('src/ย่อย/รายงาน.txt')).writeAsStringSync('สวัสดี');
    File(at('src/big.bin')).writeAsBytesSync(List.generate(3000000, (i) => Random(i >> 10).nextInt(256) ^ i & 255));
    Directory(at('data')).createSync();
    Unpack.program = sevenZip;
    Unpack.decode = null;
    app = AppState(at('data'));
    app.language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('knows archives by name, and what belongs together', () {
    for (final n in ['a.zip', 'A.RAR', 'a.7z', 'a.tar.gz', 'a.tgz', 'a.txt.xz', 'a.7z.001', 'a.r00', 'a.z01', 'a.iso']) {
      expect(isArchive(n), isTrue, reason: n);
    }
    for (final n in ['a.docx', 'a.apk', 'a.001', 'zip', 'a.jar', 'a.epub', 'a.rtf']) {
      expect(isArchive(n), isFalse, reason: n);
    }
    expect([for (final n in ['a.tar.gz', 'b.part01.rar', 'c.zip.001', 'd.v1.zip', 'e.txt.gz', '....zip']) archiveStem(n)], ['a', 'b', 'c', 'd.v1', 'e.txt', 'Archive']);
    final all = ['x.part10.rar', 'x.part2.rar', 'x.part1.rar', 'y.part1.rar', 'x.r00', 'x.rar', 'x.r01', 'x.zip', 'x.z01', 'x.7z.002', 'x.7z.001', 'x.txt'];
    expect(archiveParts('x.part2.rar', all), ['x.part1.rar', 'x.part2.rar', 'x.part10.rar']);
    expect(archiveParts('x.r01', all), ['x.rar', 'x.r00', 'x.r01']);
    expect(archiveParts('x.zip', all), ['x.zip', 'x.z01']);
    expect(archiveParts('x.7z.002', all), ['x.7z.001', 'x.7z.002']);
    expect(archiveParts('q.7z', all), ['q.7z']);
  });

  test('every language has all the texts, with the same places to fill', () {
    expect(unpackStrings.keys, languageNames.keys);
    final en = unpackStrings['en']!;
    List<String> places(String s) => [for (final m in RegExp(r'\{\d\}').allMatches(s)) m[0]!]..sort();
    for (final l in unpackStrings.entries) {
      expect(l.value.keys, en.keys, reason: l.key);
      for (final k in en.keys) {
        expect(places(l.value[k]!), places(en[k]!), reason: '${l.key} $k');
      }
    }
  });

  group('with 7-Zip', skip: needs, () {
    final whole = ['src/', 'src/a.txt', 'src/big.bin', 'src/ย่อย/', 'src/ย่อย/รายงาน.txt'];

    for (final (name, options) in [
      ('a.zip', <String>[]),
      ('a.7z', <String>[]),
      ('a.tar', <String>[]),
      ('locked.zip', ['-pa b*"1', '-mem=AES256']),
      ('old lock.zip', ['-pabc', '-mem=ZipCrypto']),
      ('locked.7z', ['-pรหัส 1']),
      ('closed.7z', ['-pรหัส 1', '-mhe=on']),
      ('we*ird?[1].zip', <String>[]),
    ]) {
      test('unpacks $name', () async {
        pack(name == 'we*ird?[1].zip' ? 'w.zip' : name, options);
        if (name == 'we*ird?[1].zip') File(at('w.zip')).renameSync(at(name));
        final pw = options.isEmpty ? '' : options.first.substring(2);
        final job = await unpack(at(name), password: pw);
        expect(job.problem, isNull);
        // One folder inside needs no other around it.
        expect(tree(out), whole);
        expect(File(p.join(out.path, 'src/big.bin')).readAsBytesSync(), File(at('src/big.bin')).readAsBytesSync());
        expect(File(p.join(out.path, 'src/ย่อย/รายงาน.txt')).readAsStringSync(), 'สวัสดี');
        expect(job.progress.files, 3);
        expect(File(at('data/unpacking')).readAsStringSync(), '');
      });
    }

    test('unpacks .tar.gz and .txz in one go', () async {
      for (final (n, o) in [('t.tar.gz', 'z'), ('u.txz', 'J')]) {
        expect(Process.runSync('tar', ['c${o}f', at(n), 'src'], workingDirectory: tmp.path).exitCode, 0);
        expect((await unpack(at(n))).problem, isNull);
        expect(tree(out), whole);
        Directory(p.join(out.path, 'src')).deleteSync(recursive: true);
      }
      final b = File(at('t.tar.gz')).readAsBytesSync();
      File(at('t.tar.gz')).writeAsBytesSync(b.sublist(0, b.length ~/ 2));
      expect((await unpack(at('t.tar.gz'))).problem?.problem, UnpackProblem.damaged);
      expect(tree(out), isEmpty);
    });

    test('unpacks a single packed file', () async {
      Process.runSync('gzip', ['-k', 'src/a.txt'], workingDirectory: tmp.path);
      File(at('src/a.txt.gz')).renameSync(at('note.txt.gz'));
      Process.runSync('bzip2', ['-k', 'src/a.txt'], workingDirectory: tmp.path);
      File(at('src/a.txt.bz2')).renameSync(at('other.txt.bz2'));
      expect((await unpack(at('note.txt.gz'))).problem, isNull);
      expect((await Unpack.look(at('other.txt.bz2'))).entries.single.name, 'other.txt');
      expect((await unpack(at('other.txt.bz2'))).problem, isNull);
      expect(tree(out).length, 2);
      expect(tree(out), contains('other.txt'));
    });

    test('RAR: with a password, in parts, and from any of the parts', () async {
      for (final n in ['rar5-psw.rar', 'rar5-hpsw.rar']) {
        final job = await unpack(data(n), password: 'password');
        expect(job.problem, isNull, reason: n);
        expect(tree(out), contains('${archiveStem(n)}/stest1.txt'));
      }
      await expectLater(Unpack.look(data('rar5-hpsw.rar')), throwsA(isA<UnpackException>().having((e) => e.problem, 'problem', UnpackProblem.password)));
      expect((await Unpack.look(data('rar5-psw.rar'))).locked, isTrue);
      expect((await unpack(data('rar3-vols.part1.rar'))).problem, isNull);
      expect(File(p.join(out.path, 'vols/bigfile.txt')).lengthSync(), 205000);
      // A part is missing.
      File(data('rar3-vols.part1.rar')).copySync(at('m.part1.rar'));
      await expectLater(Unpack.look(at('m.part1.rar')), throwsA(isA<UnpackException>().having((e) => e.problem, 'problem', UnpackProblem.damaged)));
    });

    test('7z in parts', () async {
      pack('v.7z', ['-v1m', '-mx0']);
      expect(File(at('v.7z.003')).existsSync(), isTrue);
      expect((await unpack(at('v.7z.001'))).problem, isNull);
      expect(tree(out), whole);
    });

    test('a wrong password or a damaged file leaves nothing behind', () async {
      pack('l.7z', ['-pabc']);
      pack('l.zip', ['-pabc']);
      for (final n in ['l.7z', 'l.zip']) {
        for (final pw in ['', 'bad']) {
          expect((await unpack(at(n), password: pw)).problem?.problem, UnpackProblem.password, reason: '$n "$pw"');
        }
      }
      pack('d.zip', ['-mx0']);
      final b = File(at('d.zip')).readAsBytesSync();
      b[b.length ~/ 2] ^= 255;
      File(at('d.zip')).writeAsBytesSync(b);
      expect((await unpack(at('d.zip'))).problem?.problem, UnpackProblem.damaged);
      File(at('no.rar')).writeAsStringSync('no archive');
      await expectLater(Unpack.look(at('no.rar')), throwsA(isA<UnpackException>().having((e) => e.problem, 'problem', UnpackProblem.notArchive)));
      expect(tree(out), isEmpty);
    });

    test('nothing gets out of the folder', () async {
      File(at('evil.py')).writeAsStringSync('''
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w")
z.writestr("../../evil.txt", "x"); z.writestr("/abs.txt", "x"); z.writestr("ok.txt", "x")
i = zipfile.ZipInfo("link"); i.create_system = 3; i.external_attr = 0o120777 << 16; z.writestr(i, "${tmp.path}")
z.writestr("link/pwned.txt", "x")
''');
      expect(Process.runSync('python3', ['-I', at('evil.py'), at('evil.zip')]).exitCode, 0);
      final before = tree(tmp).where((x) => !x.startsWith('out dir') && !x.startsWith('data')).toList();
      expect((await unpack(at('evil.zip'))).problem, isNull);
      expect((await unpack(data('rar5-evil-symlink-traversal.rar'))).problem, isNull);
      expect(tree(tmp).where((x) => !x.startsWith('out dir') && !x.startsWith('data')), before);
      expect(out.listSync(recursive: true, followLinks: false).whereType<Link>(), isEmpty);
    });

    test('names in the old Thai code page', () async {
      expect(Process.runSync('python3', ['tool/ci/old_zip.py', at('old.zip')]).exitCode, 0);
      // Thai starts at 0xA1 there.
      Unpack.decode = (names) async => [for (final n in names) String.fromCharCodes([for (final c in n) c < 0x80 ? c : c - 0xA0 + 0xE00])];
      expect([for (final e in (await Unpack.look(at('old.zip'))).entries) e.name], unorderedEquals(['รายงาน/รายงาน1.txt', 'รายงาน/b.txt']));
      expect((await unpack(at('old.zip'))).problem, isNull);
      expect(tree(out), ['รายงาน/', 'รายงาน/b.txt', 'รายงาน/รายงาน1.txt']);
    });

    test('existing files stay, several items get a folder, and undo takes it back', () async {
      pack('n.zip', [], ['./src/*']);
      expect((await unpack(at('n.zip'))).problem, isNull);
      expect((await unpack(at('n.zip'))).problem, isNull);
      expect(out.listSync().map((e) => p.basename(e.path)).toSet(), {'n', 'n (2)'});
      expect((await unpack(at('n.zip'), ownFolder: false)).problem, isNull);
      expect((await unpack(at('n.zip'), ownFolder: false)).problem, isNull);
      expect(tree(out), containsAll(['a.txt', 'a (2).txt', 'ย่อย/', 'ย่อย (2)/']));
      await app.undo();
      expect(tree(out), isNot(contains('a (2).txt')));
      expect(tree(out), contains('a.txt'));
    });

    test('can be paused and cancelled', () async {
      // Packed in a way that takes a second or more to read back.
      final r = Random(1);
      File(at('src/slow.txt')).writeAsBytesSync(List.generate(24 << 20, (_) => 97 + r.nextInt(16)));
      pack('h.7z', ['-m0=ppmd']);
      final c = await Unpack.look(at('h.7z'));
      final all = app.unpack(at('h.7z'), out.path, c);
      final job = app.jobs.last;
      final paused = Completer<void>();
      app.addListener(() {
        if (paused.isCompleted || job.progress.bytes == 0) return;
        job.pause();
        paused.complete();
      });
      await Future.any([paused.future, all]);
      expect(job.state, JobState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final held = job.progress.bytes;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(job.progress.bytes, held);
      expect(File(at('data/unpacking')).readAsStringSync(), contains('h.7z'.split('.').first));
      job.cancel();
      expect((await all).state, JobState.cancelled);
      expect(tree(out), isEmpty);
    });
  });

  test('what an earlier run left behind goes, this run\'s stays', () async {
    final old = Directory(at('out dir/a.ingunpart'))..createSync(), mine = Directory(at('out dir/b.ingunpart'))..createSync(), other = Directory(at('out dir/c'))..createSync();
    File(at('data/unpacking')).writeAsStringSync('1\t${old.path}\n$pid\t${mine.path}\n1\t${other.path}\n');
    await UnpackWaste(at('data')).clear();
    expect([old, mine, other].map((d) => d.existsSync()), [false, true, true]);
  });

  testWidgets('a tap shows what is inside, asks for the password again, and unpacks', skip: needs != false, (t) async {
    Native.supported = true;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => null);
    late BuildContext context;
    final row = ValueNotifier(true);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ValueListenableBuilder(
                valueListenable: row,
                builder: (_, there, _) => there
                    ? Builder(builder: (c) {
                        context = c;
                        return const SizedBox();
                      })
                    : const Text('gone')))));
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 200 && !ok(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(ok(), isTrue);
    }

    final said = <String>[];
    app.messages.stream.listen(said.add);
    await t.runAsync(() async {
      pack('p.7z', ['-pabc'], ['./src/a.txt', './src/big.bin']);
      File(at('p.7z')).renameSync(p.join(out.path, 'p.7z'));
      await app.pane.go(null, out.path);
    });
    unawaited(openEntry(context, app.pane, app.pane.entries.single));
    await until(() => find.text('a.txt').evaluate().isNotEmpty);
    expect(find.text('Put them in a new folder “p”'), findsOneWidget);
    final go = find.widgetWithText(FilledButton, 'Extract');
    expect(t.widget<FilledButton>(go).onPressed, isNull);
    // The keyboard covers the row that was tapped, and the list drops it.
    row.value = false;
    await t.pump();
    expect(context.mounted, isFalse);
    await t.enterText(find.byType(TextField), 'bad');
    await t.pump();
    await t.tap(go);
    await until(() => find.text('Wrong password').evaluate().isNotEmpty);
    await t.enterText(find.byType(TextField), 'abc');
    await t.pump();
    await t.tap(go);
    await until(() => said.isNotEmpty);
    expect(said, ['Extracted: p']);
    expect(File(p.join(out.path, 'p/a.txt')).readAsStringSync(), 'hello');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 900)));
    await t.pump(const Duration(seconds: 1));
  });
}
