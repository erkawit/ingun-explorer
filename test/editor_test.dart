import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/editor.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/share/handoff.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/editor.dart';
import 'package:ingun_explorer/ui/editor_text.dart';
import 'package:ingun_explorer/ui/open_with_text.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/share_text.dart';
import 'package:ingun_explorer/ui/sheets.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp, dir;
  late List<String> opened;
  late bool installed;
  Entry f(String name) => Entry(p.join(dir.path, name), name, false, 1, 0);
  String file(String name, List<int> bytes) => (File(p.join(dir.path, name))..writeAsBytesSync(bytes)).path;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    dir = Directory(p.join(tmp.path, 'files'))..createSync();
    opened = [];
    installed = true;
    Native.supported = Handoff.editorByChannel = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      final a = (c.arguments as Map?) ?? {};
      switch (c.method) {
        case 'hasApp':
          return installed;
        case 'editFile':
          if (installed) opened.add('editor ${p.basename(a['path'] as String)}');
          return installed;
        case 'appFor':
          return {'id': a['app'], 'name': 'Reader', 'icon': null};
        case 'openIn':
          opened.add('${a['app']} ${p.basename(a['path'] as String)}');
          return true;
      }
      return null;
    });
    app = AppState(tmp.path);
    app.language = 'en';
    app.editor = true;
    app.workspaces.add(Workspace('t', [app.freshTab()]));
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the settings file while a widget test still saves it.
    }
  });

  test('text opens in the editor, and only while the two work together', () async {
    final a = file('a.PY', utf8.encode('print("สวัสดี")'));
    await app.openFile(a);
    await app.openFile(file('Makefile', utf8.encode('all:')));
    await app.openFile(file('.gitignore', const []));
    expect(opened, ['editor a.PY', 'editor Makefile', 'editor .gitignore']);
    opened.clear();
    app.editor = false;
    app.openers['py'] = 'other';
    await app.openFile(a);
    app.editor = true;
    await app.openFile(a);
    expect(opened, ['other a.PY', 'other a.PY'], reason: 'A program chosen for the type comes first');
  });

  test('when the system refuses to start the editor, the usual program opens the file', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      if (c.method == 'editFile') throw PlatformException(code: 'error', message: 'refused');
      if (c.method == 'openIn') opened.add('usual');
      return c.method == 'openIn';
    });
    final a = file('a.txt', utf8.encode('a'));
    expect(await Handoff.edit(a), isFalse);
    expect(await app.openFile(a, 'x'), isTrue);
    expect(opened, ['usual']);
  });

  test('files with another use, and ones that are no text, stay with the system', () async {
    for (final n in ['a.bat', 'a.html', 'a.csv', 'a.pdf']) {
      expect(editorOpens(f(n)), isFalse, reason: n);
    }
    expect(editorOffers(f('a.bat')), isTrue);
    expect(editorOffers(f('a.pdf')), isFalse);
    expect(await looksLikeText(file('film.ts', [0x47, 0x40, 0, 0x10])), isFalse);
    expect(await looksLikeText(file('utf16.txt', [0xFF, 0xFE, 0x41, 0])), isTrue);
    expect(await looksLikeText(p.join(dir.path, 'gone.txt')), isFalse);
  });

  test('the switch is off at first and survives a restart', () async {
    expect(AppState(tmp.path).editor, isFalse);
    await app.save();
    expect((jsonDecode(File('${tmp.path}/ingun.json').readAsStringSync()) as Map)['textEditor'], isTrue);
  });

  test('a new file can be undone only while it is empty, and never replaces one', () async {
    final pane = app.pane;
    await pane.go(null, dir.path);
    final path = await app.newFile(pane, 'a.py');
    expect(File(path!).lengthSync(), 0);
    expect(pane.selection.single.name, 'a.py');
    expect(await app.newFile(pane, 'a.py'), isNull);
    await app.undo();
    expect(File(path).existsSync(), isFalse);
    await app.redo();
    File(path).writeAsStringSync('x');
    await app.undo();
    expect(File(path).readAsStringSync(), 'x');
  });

  test('every language has all the texts', () {
    expect(editorStrings.keys, languageNames.keys);
    for (final l in editorStrings.values) {
      expect(l.keys, editorStrings['en']!.keys);
    }
  });

  Future<BuildContext> show(WidgetTester t, {Size size = const Size(360, 900)}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext at;
    await t.pumpWidget(MaterialApp(
        key: ValueKey(app.language),
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: Builder(builder: (c) {
          at = c;
          return const SizedBox.expand();
        }))));
    return at;
  }

  /// Real files answer only outside the test's own clock.
  Future<void> wait(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    await t.pumpAndSettle(const Duration(seconds: 1));
  }

  testWidgets('the menu creates a file and opens it, in every language', (t) async {
    for (final lang in languageNames.keys) {
      app.language = lang;
      final at = await show(t);
      await t.runAsync(() => app.pane.go(null, dir.path));
      showItemMenu(at, app.pane, const Offset(20, 20)).ignore();
      await t.pumpAndSettle();
      await t.tap(find.text(tx('create')));
      await t.pumpAndSettle();
      expect(find.text(tx('text')), findsOneWidget);
      await t.ensureVisible(find.text('Python'));
      await t.tap(find.text('Python'));
      await t.pumpAndSettle();
      expect(find.text(tx('newFile')), findsOneWidget);
      await t.enterText(find.byType(TextField), '$lang.py');
      await t.pump();
      await t.tap(find.text('OK'));
      await wait(t, () => opened.isNotEmpty);
      expect(opened, ['editor $lang.py']);
      expect(File(p.join(dir.path, '$lang.py')).existsSync(), isTrue);
      opened.clear();
      app.pane.selected.clear();
    }
  });

  testWidgets('without the editor nothing is created, and the switch stays off', (t) async {
    installed = false;
    final at = await show(t, size: const Size(900, 900));
    await t.runAsync(() => app.pane.go(null, dir.path));
    showNewFileMenu(at, app.pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    await t.tap(find.text(tx('text')));
    await t.pumpAndSettle();
    expect(find.text(ts('appMissing', [editorName])), findsOneWidget);
    await t.tap(find.text(tr('close')));
    await t.pumpAndSettle();
    expect(dir.listSync(), isEmpty);

    app.editor = false;
    showSettings(at).ignore();
    await t.pumpAndSettle();
    Future<void> press() async {
      await t.scrollUntilVisible(find.text(tx('setting')), 100, scrollable: find.byType(Scrollable).first);
      // Built is not yet in view: some systems have more lines above it.
      await t.ensureVisible(find.text(tx('setting')));
      await t.pumpAndSettle();
      await t.tap(find.text(tx('setting')));
      await t.pumpAndSettle(const Duration(seconds: 1));
    }

    await press();
    expect(find.text(ts('appMissing', [editorName])), findsOneWidget);
    expect(app.editor, isFalse);
    await t.tap(find.text(tr('close')));
    await t.pumpAndSettle();
    installed = true;
    await press();
    expect(app.editor, isTrue);
  });

  testWidgets('the menu of a file names the editor, or offers it beside the usual program', (t) async {
    file('a.txt', utf8.encode('a'));
    file('a.bat', utf8.encode('echo'));
    final at = await show(t);
    final both = to('openWith', [editorName]);
    Future<void> menu(String name) async {
      app.pane.entries = [f(name)];
      app.pane.click(0);
      showItemMenu(at, app.pane, const Offset(20, 20)).ignore();
      await wait(t, () => false);
    }

    await menu('a.txt');
    expect(find.text(both), findsOneWidget);
    expect(find.text(to('openWith', ['Reader'])), findsNothing);
    Navigator.pop(at);
    await t.pumpAndSettle();
    await menu('a.bat');
    expect(find.text(to('openWith', ['Reader'])), findsOneWidget);
    await t.tap(find.text(both));
    await wait(t, () => opened.isNotEmpty);
    expect(opened, ['editor a.bat']);
    app.editor = false;
    await menu('a.bat');
    expect(find.text(both), findsNothing);
  });
}
