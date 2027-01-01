import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:ingun_explorer/ui/type_text.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  void make(List<String> names) {
    for (final n in names) {
      n.endsWith('/') ? Directory('${tmp.path}/$n').createSync() : File('${tmp.path}/$n').writeAsStringSync('x');
    }
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => c.method == 'hasStorageAccess' ? true : null);
    app = AppState('${tmp.path}/.data');
    app.language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
  });
  tearDown(() async {
    await app.pane.release();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps a file that is still being written.
    }
  });

  List<String> names() => [for (final e in app.pane.entries) e.name];

  group('list', () {
    test('finds the types of a folder and shows one of them', () async {
      make(['Box/', 'a.XLSX', 'b.xlsx', 'c.pdf', 'Minutes 8 Jun. 65', 'README', 'x.ingunpart']);
      final x = app.pane;
      await x.go(null, tmp.path);
      expect(x.types, [(folderType, 1), ('xlsx', 2), ('pdf', 1), ('', 2)]);
      x.selectAll();
      x.setType('xlsx');
      expect(names(), ['a.XLSX', 'b.xlsx']);
      expect(x.selection, hasLength(2));
      expect(x.selected, hasLength(2), reason: 'files out of sight must not stay selected');
      x.setType(folderType);
      expect(names(), ['Box']);
      x.setType('');
      expect(names(), ['Minutes 8 Jun. 65', 'README']);
      x.setType(null);
      expect(names(), hasLength(6));
    });

    test('goes back to all in another folder, and when the last file of the type is gone', () async {
      make(['Box/', 'a.pdf', 'b.txt']);
      final x = app.pane;
      await x.go(null, tmp.path);
      x.setType('pdf');
      await x.refresh();
      expect(names(), ['a.pdf']);
      File('${tmp.path}/a.pdf').deleteSync();
      await x.refresh();
      expect(x.type, isNull);
      expect(names(), ['Box', 'b.txt']);
      x.setType('txt');
      await x.go(null, '${tmp.path}/Box');
      expect((x.type, x.types.length), (null, 0));
    });

    test('something new that is to be selected comes into sight', () async {
      make(['a.pdf', 'b.txt']);
      final x = app.pane;
      await x.go(null, tmp.path);
      x.setType('pdf');
      make(['New/']);
      await x.refresh(select: x.vfs.join(tmp.path, 'New'));
      expect(x.selection.single.name, 'New');
    });
  });

  test('every language has all the texts', () {
    expect(typeStrings.keys, languageNames.keys);
    for (final s in typeStrings.values) {
      expect(s.keys, typeStrings['en']!.keys);
    }
  });

  group('path bar', () {
    Future<void> show(WidgetTester t, double width, List<String> files, {double text = 1}) async {
      t.view
        ..physicalSize = Size(width, 600)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      make(files);
      await t.runAsync(() => app.pane.go(null, tmp.path));
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: w!),
        home: Scaffold(body: PaneView(pane: app.pane, side: 0)),
      ));
      await t.pumpAndSettle();
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(app.pane.release);
      await t.pump(const Duration(seconds: 2));
    }

    final many = [for (final e in ['pdf', 'xls', 'xlsx', 'doc', 'docx', 'ppt', 'pptx', 'txt', 'png', 'jpg', 'zip', 'mp4', 'mp3', 'exe']) 'f.$e'];

    testWidgets('a button for each type where there is room', (t) async {
      await show(t, 1400, ['Box/', 'a.pdf', 'b.txt']);
      expect(find.text('All 3'), findsOneWidget);
      await t.tap(find.text('PDF 1'));
      await t.pumpAndSettle();
      expect(names(), ['a.pdf']);
      await t.tap(find.text('All 3'));
      await t.pumpAndSettle();
      expect(names(), hasLength(3));
      await end(t);
    });

    testWidgets('types that do not fit are in the menu, which then shows the one chosen', (t) async {
      await show(t, 1000, many);
      expect(find.text('All 14'), findsOneWidget);
      expect(find.text('ZIP 1'), findsNothing);
      await t.tap(find.text('More types'));
      await t.pumpAndSettle();
      await t.tap(find.text('ZIP').last);
      await t.pumpAndSettle();
      expect(names(), ['f.zip']);
      expect(find.text('More types'), findsNothing);
      expect(find.text('ZIP'), findsWidgets);
      await end(t);
    });

    testWidgets('one menu in a narrow window', (t) async {
      await show(t, 360, many);
      expect(find.text('All 14'), findsNothing);
      await t.tap(find.byIcon(Icons.filter_list));
      await t.pumpAndSettle();
      await t.tap(find.text('DOCX'));
      await t.pumpAndSettle();
      expect(names(), ['f.docx']);
      await end(t);
    });

    testWidgets('nothing runs over at any width, text size or language', (t) async {
      for (final lang in languageNames.keys) {
        app.language = lang;
        for (final w in [320.0, 500.0, 640.0, 900.0, 1920.0]) {
          await show(t, w, ['Box/', 'README', ...many], text: w == 900 ? 1.6 : 1);
          expect(t.takeException(), isNull, reason: '$lang $w');
        }
      }
      await end(t);
    });
  });

  group('icons', () {
    final cs = ColorScheme.fromSeed(seedColor: brandBlue);
    (IconData, Color) of(String name) => iconFor(Entry('', name, false, 0, 0), cs);

    test('a document, a table and slides each look their own', () {
      final doc = of('Plan.docx'), sheet = of('Budget.xlsx'), slides = of('Talk.pptx');
      expect({doc.$1, sheet.$1, slides.$1}, hasLength(3));
      expect({doc.$2, sheet.$2, slides.$2}, hasLength(3));
      expect(of('Plan.odt'), doc);
      expect(of('Plan.DOC'), doc);
      expect(of('Budget.ods'), sheet);
      expect(of('Budget.csv'), sheet);
      expect(of('Talk.odp'), slides);
      expect(of('Talk.ppt'), slides);
    });

    test('no two kinds share both shape and colour', () {
      final kinds = ['a.docx', 'a.xlsx', 'a.pptx', 'a.pdf', 'a.jpg', 'a.mp4', 'a.mp3', 'a.zip', 'a.epub', 'a.dart', 'a.txt', 'a.exe', 'a.apk'];
      final looks = {for (final k in kinds) of(k)};
      expect(looks, hasLength(kinds.length));
      expect({for (final k in kinds) of(k).$1}, hasLength(kinds.length), reason: 'a shape for each kind, for colour-blind eyes');
    });

    test('folders and unknown files stay as they were', () {
      expect(iconFor(const Entry('', 'Box', true, 0, 0), cs).$1, Icons.folder_rounded);
      expect(of('README').$1, Icons.insert_drive_file_outlined);
      expect(of('notes.txt').$1, Icons.description_outlined);
    });
  });
}
