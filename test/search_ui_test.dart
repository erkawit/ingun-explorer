import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/search.dart';
import 'package:ingun_explorer/ui/search_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart' hide showSearch;
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  String at(String a, [String? b]) => p.join(tmp.path, 'disk', a, b);

  setUp(() {
    tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync());
    app = AppState(p.join(tmp.path, 'data'))..workspaces.add(Workspace('t', []));
    app.language = 'en';
    Directory(app.dataDir).createSync();
    app.workspaces.single.tabs.add(app.freshTab());
    for (var i = 0; i < 300; i++) {
      File(at('Photos', 'trip $i.jpg')).createSync(recursive: true);
    }
    File(at('Work', 'trip budget.xlsx')).createSync(recursive: true);
  });
  tearDown(() async {
    app.search.stop();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a folder that was being watched.
    }
  });

  /// Lets the index, which lives in real time, get on.
  Future<void> real(WidgetTester t, bool Function() until) async {
    for (var i = 0; i < 200 && !until(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump();
    }
    expect(until(), isTrue);
  }

  for (final size in const [Size(1200, 800), Size(390, 800)]) {
    testWidgets('search window, ${size.width.round()} wide', (t) async {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(() => app.search.start([at('')], p.join(tmp.path, 'names')));
      await t.pumpWidget(MaterialApp(
          theme: buildTheme(Brightness.light), home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showSearch(c), child: const Text('go'))))));
      await t.tap(find.text('go'));
      await t.pump();
      expect(find.text(tf('start')), findsOneWidget);
      await real(t, () => app.search.ready && !app.search.building);

      await t.enterText(find.byType(TextField), 'trip');
      await real(t, () => find.textContaining('301 found').evaluate().isNotEmpty);
      expect(find.textContaining('trip 0.jpg', findRichText: true), findsOneWidget);

      // Far down, results come as they are scrolled to.
      await t.drag(find.byType(Scrollbar), const Offset(0, -30000));
      await t.pump();
      await real(t, () => find.textContaining('trip budget.xlsx', findRichText: true).evaluate().isNotEmpty);

      await t.tap(find.text('Documents'));
      await real(t, () => find.textContaining('1 found').evaluate().isNotEmpty);
      await t.tap(find.text('All').first);
      await t.enterText(find.byType(TextField), 'nothing at all');
      await real(t, () => find.text('No results').evaluate().isNotEmpty);

      await t.enterText(find.byType(TextField), 'budget');
      await real(t, () => find.textContaining('1 found').evaluate().isNotEmpty);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await real(t, () => find.byType(SearchBox).evaluate().isEmpty);
      expect(app.pane.path, at('Work'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    });
  }

  test('marks words in names', () {
    final cs = buildTheme(Brightness.light).colorScheme;
    List<String> bold(String name, String q) => [
          for (final s in marked(name, q, cs).children ?? const <InlineSpan>[])
            if ((s as TextSpan).style != null) s.text!
        ];
    expect(bold('Report 2026.pdf', '2026 rep'), ['Rep', '2026']);
    expect(bold('รายงานประชุม.docx', 'ประชุม'), ['ประชุม']);
    expect(bold('a.txt', 'size:>1mb !a'), isEmpty);
  });

  test('every language has every text', () {
    for (final e in searchStrings.entries) {
      expect(e.value.keys, searchStrings['en']!.keys, reason: e.key);
    }
  });
}
