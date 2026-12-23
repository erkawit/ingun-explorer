import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/delete_log.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/trash.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/delete.dart';
import 'package:ingun_explorer/ui/delete_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late File file;
  setUp(() {
    tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync());
    Trash.volumes = [tmp.path];
    app = AppState(tmp.path)..language = 'th';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    file = File(p.join(tmp.path, 'a.txt'))..writeAsStringSync('hello');
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Opens the confirmation for a.txt and leaves it on the screen.
  Future<void> ask(WidgetTester t, {bool forever = false}) async {
    t.view.physicalSize = const Size(1000, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() => app.pane.go(null, tmp.path));
    app.pane.selected.add(file.path);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => Scaffold(body: TextButton(onPressed: () => confirmDelete(c, app.pane, forever: forever), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  }

  /// Lets the real file work behind a tap finish.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump();
    }
    // The folder is watched while it is open; stop before the test ends.
    await t.runAsync(() => app.pane.go(null, ''));
    await t.pump(const Duration(seconds: 2));
  }

  FilledButton button(WidgetTester t) => t.widget(find.byType(FilledButton));

  test('every language has every text', () {
    final en = deleteStrings['en']!;
    for (final l in languageNames.keys) {
      expect(deleteStrings[l]!.keys.toSet(), en.keys.toSet(), reason: l);
      for (final k in en.keys) {
        if (l == 'ru' && const {'toTrash', 'askOne', 'askMany'}.contains(k)) continue; // names the bin itself
        for (final m in ['{0}', '{1}', '{2}']) {
          expect(deleteStrings[l]![k]!.contains(m), en[k]!.contains(m), reason: '$l $k $m');
        }
      }
    }
  });

  testWidgets('permanent delete waits for the clock and for the tick', (t) async {
    await ask(t, forever: true);
    expect(find.text('a.txt'), findsOneWidget);
    await t.tap(find.byType(Checkbox));
    await t.pump();
    expect(button(t).onPressed, isNull, reason: 'the clock still runs');
    await t.pump(const Duration(seconds: 1));
    expect(button(t).onPressed, isNull);
    for (var i = 0; i < deleteWait; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(button(t).onPressed, isNotNull);
    await t.tap(find.byType(Checkbox));
    await t.pump();
    expect(button(t).onPressed, isNull, reason: 'not ticked');
    await t.tap(find.byType(Checkbox));
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await settle(t);
    expect(file.existsSync(), isFalse);
    // The bin is the machine's own and may hold other things.
    expect((await t.runAsync(Trash.list))!.where((x) => x.original == file.path), isEmpty);
    final r = (await t.runAsync(DeleteLog(tmp.path).read))!.single;
    expect((r.paths.single, r.count, r.bytes, r.finished, r.error), (file.path, 1, 5, true, null));
  });

  testWidgets('Enter does not confirm a permanent delete', (t) async {
    await ask(t, forever: true);
    for (var i = 0; i <= deleteWait; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(find.byType(AlertDialog), findsNothing);
    expect(file.existsSync(), isTrue);
    expect(DeleteLog(tmp.path).file.existsSync(), isFalse);
  });

  testWidgets('the keyboard alone can tick and confirm', (t) async {
    await ask(t, forever: true);
    for (var i = 0; i <= deleteWait; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(button(t).onPressed, isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(file.existsSync(), isFalse);
  });

  testWidgets('moving to the trash asks once, without a wait or a record', (t) async {
    await ask(t);
    expect(find.byType(Checkbox), findsNothing);
    expect(file.existsSync(), isTrue);
    expect(button(t).onPressed, isNotNull);
    await t.tap(find.text(tr('cancel')));
    await settle(t);
    expect(file.existsSync(), isTrue);
  });

  testWidgets('the trash question moves the file and undo brings it back', (t) async {
    await ask(t);
    await t.tap(find.byType(FilledButton));
    await settle(t);
    expect(file.existsSync(), isFalse);
    expect(DeleteLog(tmp.path).file.existsSync(), isFalse);
    await t.runAsync(app.undo);
    expect(file.readAsStringSync(), 'hello');
  }, skip: !Platform.isLinux); // The system's own bin on the others is tried in core_test.

  test('a failed delete is on record, and a broken line is passed over', () async {
    final log = DeleteLog(tmp.path);
    final a = await log.confirmed(['/x/1'], place: 'NAS');
    await log.finished(a, 'No permission');
    log.file.writeAsStringSync('{"id": 5, "wh', mode: FileMode.append);
    log.file.writeAsStringSync('\n', mode: FileMode.append);
    await log.confirmed([for (var i = 0; i < 500; i++) '/x/$i']);
    final r = await log.read();
    expect([for (final x in r) (x.place, x.count, x.paths.length, x.finished, x.error)],
        [('', 500, DeleteLog.maxPaths, false, null), ('NAS', 1, 1, true, 'No permission')]);
  });

  test('delete tells what went wrong', () async {
    final gone = (await LocalVfs().stat(file.path))!;
    file.deleteSync();
    app.pane.path = tmp.path;
    expect(await app.delete(app.pane, [gone], forever: true), isNotNull);
    expect(await app.delete(app.pane, <Entry>[], forever: true), isNull);
  });
}
