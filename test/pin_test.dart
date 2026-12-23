import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/drag.dart';
import 'package:ingun_explorer/ui/home.dart';
import 'package:ingun_explorer/ui/pane.dart';
import 'package:ingun_explorer/ui/pin_text.dart';
import 'package:ingun_explorer/ui/sidebar.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final nas = ConnSpec(id: 'n1', kind: ConnKind.smb, name: 'NAS', host: 'nas');

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => c.method == 'hasStorageAccess' ? true : null);
    app = AppState(tmp.path);
    app.language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    // Shown without reading the disk, which widget tests cannot wait for.
    app.pane
      ..path = '/d'
      ..entries = [for (final n in ['Alpha', 'Beta']) Entry('/d/$n', n, true, 0, 0), const Entry('/d/note.txt', 'note.txt', false, 1, 0)];
  });
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps the settings file while a widget test still saves it.
    }
  });

  List<String> pinned() => [for (final x in app.pins) x.path];

  group('list', () {
    test('a folder is pinned once, per place it is on', () {
      app.connections.add(nas);
      expect(app.pin(null, ['/a', '/b', '/a']), isTrue);
      expect(app.pin(null, ['/a']), isFalse);
      expect(app.pin(nas, ['/a']), isTrue);
      expect(pinned(), ['/a', '/b', '/a']);
      app.unpin(null, '/a');
      expect([for (final x in app.pins) (x.conn?.id, x.path)], [(null, '/b'), ('n1', '/a')]);
    });

    test('a connection that is not saved cannot be pinned; a removed one takes its pins along', () {
      expect(app.pin(nas, ['/a']), isFalse);
      app.connections.add(nas);
      app.pin(nas, ['/a']);
      app.pin(null, ['/b']);
      app.removeConnection(nas);
      expect(pinned(), ['/b']);
    });

    test('a renamed or moved folder stays pinned, and so do folders inside it', () async {
      final root = tmp.path;
      for (final d in ['One/In', 'One2', 'To']) {
        Directory('$root/$d').createSync(recursive: true);
      }
      app.pin(null, ['$root/One', '$root/One/In', '$root/One2']);
      app.pane.path = root;
      await app.rename(app.pane, [('$root/One', '$root/Uno')]);
      String local(String x) => x.replaceAll('\\', '/').replaceFirst(root.replaceAll('\\', '/'), '');
      expect(pinned().map(local), ['/Uno', '/Uno/In', '/One2']);
      await app.undo();
      expect(pinned().map(local), ['/One', '/One/In', '/One2']);
      await app.transfer([Entry('$root/One', 'One', true, 0, 0)], null, null, '$root/To', move: true);
      expect(pinned().map(local), ['/To/One', '/To/One/In', '/One2']);
      // A copy leaves the pin where it was.
      await app.transfer([Entry('$root/One2', 'One2', true, 0, 0)], null, null, '$root/To', move: false);
      expect(pinned().map(local).last, '/One2');
    });

    test('a folder moved to where another pinned one was leaves one pin', () async {
      final root = tmp.path;
      for (final d in ['a/x', 'b/x']) {
        Directory('$root/$d').createSync(recursive: true);
      }
      app.pin(null, ['$root/b/x', '$root/a/x']);
      Directory('$root/b/x').deleteSync();
      await app.transfer([Entry('$root/a/x', 'x', true, 0, 0)], null, null, '$root/b', move: true);
      expect(app.pins, hasLength(1));
      expect(app.isPinned(null, '$root/b/x'), isTrue);
    });

    test('pins are saved, without a password or anything else of the connection', () async {
      app.connections.add(nas);
      app.pin(null, ['/a']);
      app.pin(nas, ['/b']);
      await app.save();
      expect((jsonDecode(File('${tmp.path}/ingun.json').readAsStringSync()) as Map)['pins'], [{'c': null, 'p': '/a'}, {'c': 'n1', 'p': '/b'}]);
    });

    test('every language has all the texts', () {
      expect(pinStrings.keys, languageNames.keys);
      for (final s in pinStrings.values) {
        expect(s.keys, pinStrings['en']!.keys);
      }
    });
  });

  // The whole page listens for system requests, which only one per run may do.
  Widget wide() => Scaffold(
      body: NativeDrops(
          child: ListenableBuilder(
              listenable: app,
              builder: (_, _) => Row(children: [const SizedBox(width: 228, child: Sidebar()), Expanded(child: PaneView(pane: app.pane, side: 0))]))));
  Future<void> show(WidgetTester t, Size size, [Widget? home]) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: home ?? wide()));
    await t.pump();
  }

  /// Picks something up by its name; the caller lets go.
  Future<TestGesture> grab(WidgetTester t, String name) async {
    final g = await t.startGesture(t.getCenter(find.text(name)), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(12, 12));
    await g.moveBy(const Offset(12, 12));
    await t.pump(const Duration(milliseconds: 300));
    return g;
  }

  Future<void> dropOn(WidgetTester t, TestGesture g, Offset at) async {
    await g.moveTo(at);
    await t.pump();
    await g.up();
    await t.pump(const Duration(milliseconds: 300));
  }

  /// Lets the saving and the message on the screen run out.
  Future<void> settle(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  }

  testWidgets('dragging a folder shows where to pin it, and dropping it there pins it', (t) async {
    await show(t, const Size(1100, 800));
    expect(find.text('Drop here to pin'), findsNothing);
    final g = await grab(t, 'Alpha');
    expect(find.text('Drop here to pin'), findsOneWidget);
    await dropOn(t, g, t.getCenter(find.text('Drop here to pin')));
    expect(pinned(), ['/d/Alpha']);
    expect(find.text('Drop here to pin'), findsNothing);
    expect(app.jobs, isEmpty);
    await settle(t);
  });

  testWidgets('a folder dropped on a pinned one is pinned too, not moved into it', (t) async {
    app.pins.add(const Pin(null, '/x/Work'));
    await show(t, const Size(1100, 800));
    final g = await grab(t, 'Beta');
    await dropOn(t, g, t.getCenter(find.text('Work')));
    expect(pinned(), ['/x/Work', '/d/Beta']);
    expect(app.jobs, isEmpty);
    await settle(t);
  });

  testWidgets('a file is not offered to be pinned, and an abandoned drag leaves nothing', (t) async {
    await show(t, const Size(1100, 800));
    var g = await grab(t, 'note.txt');
    expect(find.text('Drop here to pin'), findsNothing);
    await dropOn(t, g, t.getCenter(find.text('Pinned')));
    expect(app.pins, isEmpty);
    g = await grab(t, 'Alpha');
    await dropOn(t, g, t.getCenter(find.text('note.txt')) + const Offset(300, 200));
    expect(inHand.value, isNull);
    expect(app.pins, isEmpty);
    expect(app.jobs, isEmpty);
    await settle(t);
  });

  testWidgets('in a narrow window the sidebar opens at the left edge', (t) async {
    app.grid = true;
    await show(t, const Size(420, 800), const HomePage());
    expect(find.byType(Sidebar), findsNothing);
    final g = await grab(t, 'Alpha');
    await g.moveTo(const Offset(15, 400));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(Sidebar), findsOneWidget);
    await dropOn(t, g, t.getCenter(find.text('Drop here to pin')));
    expect(pinned(), ['/d/Alpha']);
    await settle(t);
  });

  testWidgets('the menu pins, the button on the row unpins', (t) async {
    await show(t, const Size(1100, 800));
    await t.tap(find.text('Beta'), buttons: kSecondaryButton);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Pin to sidebar'));
    await t.pump(const Duration(milliseconds: 400));
    expect(pinned(), ['/d/Beta']);
    await t.pump();
    await t.tap(find.descendant(of: find.byType(Sidebar), matching: find.byIcon(Icons.push_pin)));
    await t.pump();
    expect(app.pins, isEmpty);
    await settle(t);
  });

  testWidgets('a folder dropped from another program is pinned', (t) async {
    final dir = Directory('${tmp.path}/Out')..createSync();
    app.pins.add(const Pin(null, '/x/Work'));
    await show(t, const Size(1100, 800));
    Native.supported = true;
    Native.init();
    final at = t.getCenter(find.text('Work'));
    final call = const StandardMethodCodec().encodeMethodCall(MethodCall('dragDrop', {'x': at.dx, 'y': at.dy, 'paths': [dir.path]}));
    await t.runAsync(() async {
      await t.binding.defaultBinaryMessenger.handlePlatformMessage('ingun/native', call, (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(pinned(), ['/x/Work', dir.path]);
    expect(app.jobs, isEmpty);
    await settle(t);
  });
}
