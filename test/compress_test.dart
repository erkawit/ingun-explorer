import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/share/handoff.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/compress_text.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/share_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Entry f(String name, {bool dir = false}) => Entry('/d/$name', name, dir, 1, 0);

  test('each choice is offered only where IngUn Compress can do it', () {
    List<String> on(List<Entry> l, {bool windows = false, bool android = false}) =>
        [for (final t in compressTasks(l, windows: windows, android: android)) t.name];
    expect(on([]), isEmpty);
    expect(on([f('a.txt')]), ['compress', 'open']);
    expect(on([f('a.7Z')], windows: true), ['compress', 'extract', 'open']);
    // Elsewhere it would unpack the archive instead of packing it.
    expect(on([f('a.tar.gz')]), ['extract', 'open']);
    expect(on([f('a.zip'), f('b.zip')]), ['compress', 'open']);
    expect(on([f('folder.zip', dir: true)]), ['compress', 'open']);
    expect(on([f('a.txt'), f('d', dir: true)], android: true), isEmpty);
    expect(on([f('a.rar')], android: true), ['extract', 'open']);
  });

  test('every language has all the texts', () {
    expect(compressStrings.keys, languageNames.keys);
    for (final l in compressStrings.values) {
      expect(l.keys, compressStrings['en']!.keys);
    }
  });

  testWidgets('the menu leads to IngUn Compress, or to where to get it', (t) async {
    t.view
      ..physicalSize = const Size(360, 900)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final tmp = Directory.systemTemp.createTempSync('ingun');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final asked = <Object?>[];
    // Stands in for the system, which has no such app.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      if (c.method == 'openApp') {
        asked.add(c.arguments);
        return false;
      }
      return null;
    });
    app = AppState(tmp.path);
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    for (final lang in languageNames.keys) {
      app.language = lang;
      late BuildContext at;
      await t.pumpWidget(MaterialApp(
          key: ValueKey(lang),
          theme: buildTheme(Brightness.light),
          home: Scaffold(body: Builder(builder: (c) {
            at = c;
            return const SizedBox.expand();
          }))));
      final pane = app.pane..entries = [f('a.zip')];
      pane.click(0);
      showItemMenu(at, pane, const Offset(20, 20)).ignore();
      await t.pumpAndSettle();
      expect(find.text(ts('compress')), findsOneWidget, reason: 'The quick ZIP stays where it was');
      await t.ensureVisible(find.text('IngUn Compress'));
      await t.tap(find.text('IngUn Compress'));
      await t.pumpAndSettle();
      expect(find.text(tc('open')), findsOneWidget);
      await t.tap(find.text(tc('extract')));
      await t.pumpAndSettle();
      // The computer that runs this test does not have it.
      expect(find.text(ts('appMissing', ['IngUn Compress'])), findsOneWidget);
      await t.tap(find.text(tr('close')));
      await t.pumpAndSettle();
    }
    if (Platform.isMacOS) expect(asked, everyElement({'app': 'compress', 'paths': ['/d/a.zip']}));
    if (Platform.isMacOS) expect(asked, hasLength(languageNames.length));
  });
}
