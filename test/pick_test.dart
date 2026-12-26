import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/pick/page.dart';
import 'package:ingun_explorer/pick/request.dart';
import 'package:ingun_explorer/pick/text.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Entry file(String n) => Entry('/d/$n', n, false, 1, 0);
  const folder = Entry('/d/sub', 'sub', true, 0, 0);
  Future<bool> known(String x) async => const {'.txt', '.png', '.jpg'}.contains(x);

  PickRequest save({String ext = 'txt', String filters = 'filter\tText\t*.txt\nfilter\tPictures\t*.png;*.jpg\nfilter\tAll\t*.*\n', int options = 0x2, int type = 1}) =>
      PickRequest.parse('mode\tsave\nextension\t$ext\noptions\t$options\ntype\t$type\n$filters');

  group('request', () {
    test('is read as the other program wrote it', () {
      final r = PickRequest.parse('mode\topen\nowner\t12\ntitle\tแนบไฟล์\nok\t&Open\ncancel\tยกเลิก(&C)\nfolder\tC:\\งาน\nname\ta.txt\n'
          'options\t${0x200 | 0x1000}\ntype\t2\nfilter\tรูปภาพ\t*.png; *.JPG\nfilter\tทั้งหมด\t*.*\nplace\tD:\\\n');
      expect((r.mode, r.title, r.ok, r.cancel, r.folder, r.name, r.type), (PickMode.open, 'แนบไฟล์', 'Open', 'ยกเลิก', r'C:\งาน', 'a.txt', 1));
      expect((r.many, r.mustExist, r.asksBeforeReplacing), (true, true, false));
      expect(r.places, [r'D:\']);
      expect(r.filters.first.label, 'รูปภาพ (*.png; *.JPG)');
      expect(r.shows(file('x.doc')), isTrue);
      r.type = 0;
      expect([for (final n in ['a.PNG', 'b.jpg', 'png', 'c.png.txt']) r.shows(file(n))], [true, true, false, false]);
      expect(r.shows(folder), isTrue);
    });

    test('nothing in it is still a request', () {
      final r = PickRequest.parse('');
      expect((r.mode, r.filter, r.shows(file('x'))), (PickMode.open, null, true));
      expect(PickRequest.parse('type\t9\nfilter\ta\t*.a\n').type, 0);
    });

    test('only folders where a folder is wanted', () {
      final r = PickRequest.parse('mode\tfolder\n');
      expect((r.shows(folder), r.shows(file('a'))), (true, false));
    });

    test('several names stand in quotes', () {
      expect(PickRequest.names(' my file.txt '), ['my file.txt']);
      expect(PickRequest.names('"a b.txt" "c.txt"'), ['a b.txt', 'c.txt']);
      expect(PickRequest.join(['a b', 'c']), '"a b" "c"');
    });
  });

  group('ending', () {
    test('is added where it is missing', () async {
      expect(await save().withEnding('note', known), 'note.txt');
      expect(await save().withEnding('note.TXT', known), 'note.TXT');
      expect(await save().withEnding('minutes v1.2', known), 'minutes v1.2.txt');
      expect(await save().withEnding('note.', known), 'note.txt');
      // One that Windows knows was meant, unless only listed types will do.
      expect(await save().withEnding('note.png', known), 'note.png');
      expect(await save(options: 0x4).withEnding('note.png', known), 'note.png.txt');
      expect(await save(type: 3).withEnding('note', known), 'note.txt');
      expect(await save(type: 2).withEnding('note', known), 'note.png');
      expect(await save(ext: 'jpg', type: 2).withEnding('note', known), 'note.jpg');
      expect(await save(ext: '').withEnding('note', known), 'note');
    });

    test('follows the type', () {
      final r = save();
      final before = r.filter!;
      r.type = 1;
      expect(r.retyped('note.txt', before), 'note.png');
      expect(r.retyped('note.jpg', before), 'note.jpg');
      expect(r.retyped('note', before), 'note');
    });
  });

  group('step', () {
    late Directory d;
    setUp(() {
      d = Directory.systemTemp.createTempSync('pick');
      File(p.join(d.path, 'a.txt')).writeAsStringSync('a');
      File(p.join(d.path, 'b.png')).writeAsStringSync('b');
      Directory(p.join(d.path, 'sub')).createSync();
    });
    tearDown(() => d.deleteSync(recursive: true));
    PickRequest open([int options = 0x1000]) => PickRequest.parse('mode\topen\noptions\t$options\nfilter\tT\t*.txt\n');
    String at(String n) => p.join(d.path, n);

    test('open', () async {
      Future<PickStep?> go(String t, [int o = 0x1000]) => pickStep(open(o), d.path, t, known);
      expect((await go('a.txt') as PickDone).paths, [at('a.txt')]);
      expect((await go('a') as PickDone).paths, [at('a.txt')], reason: 'the listed type is tried');
      expect((await go(at('b.png')) as PickDone).paths, [at('b.png')]);
      expect((await go('"a.txt" "b.png"', 0x1200) as PickDone).paths, [at('a.txt'), at('b.png')]);
      expect((await go('"a.txt" "b.png"') as PickDone).paths, [at('a.txt')], reason: 'only one was asked for');
      expect((await go('sub') as PickGo).folder, at('sub'));
      expect((await go('..') as PickGo).folder, d.parent.path);
      expect((await go('*.png') as PickOnly).pattern, '*.png');
      expect((await go('no.txt') as PickProblem).what, PickTrouble.missing);
      expect((await go('no.txt', 0) as PickDone).paths, [at('no.txt')]);
      expect((await go('no.txt', 0x2000) as PickDone).creates, isTrue);
      expect(await go(''), isNull);
      expect(await pickStep(open(), '', 'a.txt', known), isNull, reason: 'the start page is no folder');
    });

    test('save', () async {
      Future<PickStep?> go(String t, [int o = 0x2]) => pickStep(save(options: o), d.path, t, known);
      final fresh = await go('new') as PickDone;
      expect(fresh.paths, [at('new.txt')]);
      expect(fresh.replaces, isFalse);
      expect(File(at('new.txt')).existsSync(), isFalse, reason: 'the trial leaves nothing behind');
      expect((await go('a') as PickDone).replaces, isTrue);
      expect((await go('a', 0) as PickDone).replaces, isFalse);
      expect(File(at('a.txt')).readAsStringSync(), 'a');
      if (Platform.isWindows) expect((await go('a|b') as PickProblem).what, PickTrouble.badName);
      expect((await go(p.join('gone', 'x')) as PickProblem).what, PickTrouble.missing);
      expect((await go('sub') as PickGo).folder, at('sub'));
    });

    test('folder', () async {
      final r = PickRequest.parse('mode\tfolder\n');
      expect((await pickStep(r, d.path, '', known) as PickDone).paths, [d.path]);
      expect((await pickStep(r, d.path, 'sub', known) as PickDone).paths, [at('sub')]);
      expect((await pickStep(r, d.path, 'a.txt', known) as PickProblem).what, PickTrouble.missing);
      expect(await pickStep(r, '', '', known), isNull);
    });
  });

  test('every language has every text', () {
    expect(pickStrings.keys, unorderedEquals(languageNames.keys));
    for (final l in pickStrings.values) {
      expect(l.keys, unorderedEquals(pickStrings['en']!.keys));
      for (final k in l.keys) {
        expect(l[k]!.contains('{0}'), pickStrings['en']![k]!.contains('{0}'), reason: k);
      }
    }
    // Shown by their names.
    expect(pickStrings['en']!.keys, containsAll([for (final x in PickTrouble.values) x.name]));
  });

  group('window', () {
    late Directory d;
    final sent = <String>[];
    setUp(() {
      d = Directory.systemTemp.createTempSync('pick');
      for (final n in ['a.txt', 'b.txt', 'c.png']) {
        File(p.join(d.path, n)).writeAsStringSync(n);
      }
      Directory(p.join(d.path, 'sub')).createSync();
      sent.clear();
      Native.supported = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
        if (c.method == 'pickSend') sent.add((c.arguments as Map)['text'] as String);
        if (c.method == 'pickClose') sent.add('(closed)');
        return null;
      });
      app = AppState(d.path)
        ..language = 'en'
        ..guest = true;
      app.workspaces.add(Workspace('', [app.freshTab()]));
    });
    tearDown(() {
      Native.supported = Platform.isWindows || Platform.isAndroid || Platform.isMacOS;
      try {
        d.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows still watches it.
      }
    });

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> show(WidgetTester t, String request) async {
      t.view
        ..physicalSize = const Size(1040, 660)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: PickPage(request: PickRequest.parse('folder\t${d.path}\n$request'))));
      await settle(t);
    }

    FocusNode tester(WidgetTester t) => t.widget<TextField>(find.byType(TextField).last).focusNode!;

    Future<void> done(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }

    testWidgets('opens the file that is clicked', (t) async {
      await show(t, 'mode\topen\noptions\t${0x1200}\nfilter\tText\t*.txt\nfilter\tAll\t*.*\n');
      expect(find.text('a.txt'), findsOneWidget);
      expect(find.text('c.png'), findsNothing);
      await t.tap(find.text('b.txt'));
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Open'));
      await settle(t);
      expect(sent.last, 'file\t${p.join(d.path, 'b.txt')}\nok\n');
      await done(t);
    });

    testWidgets('a folder is entered, not chosen, when a file is wanted', (t) async {
      await show(t, 'mode\topen\n');
      await t.tap(find.text('sub'));
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Open'));
      await settle(t);
      expect(app.pane.path, p.join(d.path, 'sub'));
      expect(sent.where((s) => s.contains('ok')), isEmpty);
      await done(t);
    });

    testWidgets('asks before a file is replaced', (t) async {
      await show(t, 'mode\tsave\nname\ta.txt\noptions\t2\n');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(sent.where((s) => s.contains('ok')), isEmpty);
      await t.tap(find.widgetWithText(FilledButton, 'Replace'));
      await settle(t);
      expect(sent.last, 'file\t${p.join(d.path, 'a.txt')}\nok\n');
      await done(t);
    });

    testWidgets('chooses the folder that is open', (t) async {
      await show(t, 'mode\tfolder\n');
      expect(find.text('a.txt'), findsNothing);
      await t.tap(find.widgetWithText(FilledButton, 'Select folder'));
      await settle(t);
      expect(sent.last, 'file\t${d.path}\nok\n');
      await done(t);
    });

    testWidgets('shows what the other program adds, and tells it when it is used', (t) async {
      await show(t, 'mode\tsave\nname\tx\ncontrol\t7\tbutton\t3\t&Upload from mobile\t\t0\t0\n'
          'control\t8\tcheck\t3\tOnly once\t\t1\t0\ncontrol\t9\tlist\t3\t\t\t0\t2\t1\t3\tANSI\t2\t3\tUTF-8\t5\t1\thidden\ncontrol\t10\tbutton\t1\tNot shown\t\t0\t0\n');
      expect(find.text('Not shown'), findsNothing);
      await t.tap(find.text('Upload from mobile'));
      expect(sent.last, 'button\t7\t\n');
      await t.tap(find.byType(Checkbox));
      expect(sent.last, 'check\t8\t0\n');
      await t.tap(find.text('UTF-8'));
      await settle(t);
      expect(find.text('hidden'), findsNothing);
      await t.tap(find.text('ANSI').last);
      await settle(t);
      expect(sent.last, 'item\t9\t1\n');
      Native.pickAnswers.add('control\t7\tbutton\t3\tWaiting\t\t0\t0');
      await settle(t);
      expect(find.text('Waiting'), findsOneWidget);
      await done(t);
    });

    testWidgets('can be left, for good or for the one of Windows', (t) async {
      await show(t, 'mode\topen\n');
      expect(tester(t).hasPrimaryFocus, isTrue, reason: 'typing starts at once');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(sent.sublist(sent.length - 2), ['cancel\n', '(closed)']);
      await t.tap(find.text('Use the Windows dialog'));
      await settle(t);
      expect(sent.sublist(sent.length - 2), ['windows\n', '(closed)']);
      expect(File(p.join(d.path, 'ingun.json')).existsSync(), isFalse, reason: 'the settings are not ours to write');
      await done(t);
    });
  });
}
