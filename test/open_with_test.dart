import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/apps.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/open_with.dart';
import 'package:ingun_explorer/ui/open_with_text.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late List<String> opened;
  late Map<String, String> installed;
  Entry f(String name) => Entry('/d/$name', name, false, 1, 0);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    opened = [];
    // The system's own choice has no id.
    installed = {'': 'Reader', 'edit': 'Editor'};
    Native.supported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      final a = (c.arguments as Map?) ?? {};
      Map<String, Object?>? of(String id) => installed.containsKey(id) ? {'id': id, 'name': installed[id], 'icon': null} : null;
      switch (c.method) {
        case 'appFor':
          return of(a['app'] as String);
        case 'appsFor':
          return [for (final id in installed.keys) of(id)];
        case 'openIn':
          if (!installed.containsKey(a['app'])) return false;
          opened.add('${a['app']} ${a['path']}');
          return true;
      }
      return null;
    });
    app = AppState(tmp.path);
    app.language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the settings file while a widget test still saves it.
    }
  });

  test('programs that run by themselves are left alone', () {
    expect(opensInApp(f('a.pdf'), windows: true), isTrue);
    expect(opensInApp(f('a.EXE'), windows: true), isFalse);
    expect(opensInApp(f('a.exe'), windows: false), isTrue);
    expect(opensInApp(const Entry('/d', 'd', true, 0, 0)), isFalse);
  });

  test('a chosen program opens its type only, whatever the case of the name', () async {
    app.openers['pdf'] = 'edit';
    expect(await app.openFile('/d/A.PDF'), isTrue);
    expect(opened, ['edit /d/A.PDF']);
    // Asked for by name, a missing program is an error, not a reason to use another.
    expect(await app.openFile('/d/a.txt', 'gone'), isFalse);
    expect(opened, hasLength(1));
  });

  test('the choice survives a restart', () async {
    app.openers['pdf'] = 'edit';
    await app.save();
    expect((jsonDecode(File('${tmp.path}/ingun.json').readAsStringSync()) as Map)['openWith'], {'pdf': 'edit'});
  });

  test('every language has all the texts, with the same places to fill', () {
    expect(openStrings.keys, languageNames.keys);
    for (final l in openStrings.values) {
      expect(l.keys, openStrings['en']!.keys);
      for (final k in l.keys) {
        expect(l[k]!.contains('{0}'), openStrings['en']![k]!.contains('{0}'), reason: '$k: ${l[k]}');
      }
    }
  });

  Future<BuildContext> show(WidgetTester t, {Size size = const Size(360, 740)}) async {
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

  testWidgets('the menu starts with the program, and a new choice moves in', (t) async {
    final at = await show(t);
    final pane = app.pane..entries = [f('a.pdf')];
    pane.click(0);
    showItemMenu(at, pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    final first = t.getTopLeft(find.text('Open with Reader')).dy;
    expect(first, lessThan(t.getTopLeft(find.text('Open with another program…')).dy));
    expect(first, lessThan(t.getTopLeft(find.text(tr('quickLook'))).dy));

    await t.tap(find.text('Open with another program…'));
    await t.pumpAndSettle();
    await t.tap(find.text('Editor'));
    await t.pumpAndSettle();
    await t.tap(find.text('Just once'));
    await t.pumpAndSettle();
    expect(opened, ['edit /d/a.pdf']);
    expect(app.openers, isEmpty);

    showItemMenu(at, pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    await t.tap(find.text('Open with another program…'));
    await t.pumpAndSettle();
    await t.tap(find.text('Editor'));
    await t.pumpAndSettle();
    await t.tap(find.text('Always for .pdf'));
    // Lets the settings save itself.
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(app.openers, {'pdf': 'edit'});

    showItemMenu(at, pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    expect(find.text('Open with Editor'), findsOneWidget);
    Navigator.pop(at);
    await t.pumpAndSettle();

    showItemMenu(at, pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(opened, hasLength(3), reason: 'The first line is one arrow key away');

    installed.remove('edit');
    showItemMenu(at, pane, const Offset(20, 20)).ignore();
    await t.pumpAndSettle();
    expect(find.text('Open with Reader'), findsOneWidget);
  });

  testWidgets('the window fits a narrow phone in every language', (t) async {
    installed = {'': 'Reader', for (var i = 0; i < 30; i++) 'x$i': 'A program with quite a long name, number $i'};
    for (final lang in languageNames.keys) {
      app.language = lang;
      final at = await show(t);
      showDialog<void>(context: at, builder: (_) => AppChooser(entry: f('A rather long file name that needs two lines to show.numbers'))).ignore();
      await t.pumpAndSettle();
      expect(find.text(to('system')), findsOneWidget);
      expect(find.text(to('always', ['numbers'])), findsOneWidget);
      Navigator.pop(at);
      await t.pumpAndSettle();
    }
  });
}
