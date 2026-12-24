import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/burn.dart';
import 'package:ingun_explorer/core/delete_log.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/burn.dart';
import 'package:ingun_explorer/ui/burn_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late Map<String, Object?> answers;
  late List<MethodCall> calls;
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, Object?> drive(String device, String name, int size, [List<String> paths = const []]) =>
      {'device': device, 'id': '$name|$size', 'name': name, 'size': size, 'paths': paths};
  Map<String, Object?> burner(String disc, {bool blank = false, bool erasable = false, int size = 4700000000}) =>
      {'id': 'b-$disc', 'name': 'ASUS DRW ($disc)', 'disc': disc, 'blank': blank, 'erasable': erasable, 'size': size};

  setUp(() {
    tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync());
    answers = {};
    calls = [];
    Native.supported = Burn.discs = true;
    messenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      calls.add(c);
      final a = answers[c.method];
      return a is Future ? await a : a;
    });
    Native.init();
    app = AppState(tmp.path)..language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// An image as large as [blocks] of 2 KB.
  Entry image(String name, {int blocks = 40, bool disc = true, bool boot = true}) {
    final b = Uint8List(blocks * 2048);
    if (disc) b.setAll(16 * 2048 + 1, 'CD001'.codeUnits);
    if (boot) b.setAll(510, [0x55, 0xAA]);
    final f = File(p.join(tmp.path, name))..writeAsBytesSync(b);
    return Entry(f.path, name, false, b.length, 0);
  }

  /// Waits a moment, or as long as it takes until something is [there].
  Future<void> settle(WidgetTester t, [bool Function()? there]) async {
    for (var i = 0; there == null ? i < 25 : i < 1000 && !there(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, void Function(BuildContext) f) async {
    t.view.physicalSize = const Size(1000, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => f(c), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await settle(t, () => find.byType(AlertDialog).evaluate().isNotEmpty);
    await settle(t);
  }

  FilledButton button(WidgetTester t) => t.widget(find.byType(FilledButton));
  Future<void> wait(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  test('an image is known by its first bytes', () async {
    final both = await DiscImage.look(image('a.iso').path), raw = await DiscImage.look(image('b.img', disc: false).path);
    final windows = await DiscImage.look(image('c.iso', boot: false).path);
    expect([both.disc, both.drive, raw.disc, raw.drive, windows.disc, windows.drive], [true, true, false, true, true, false]);
    final small = File(p.join(tmp.path, 'd.iso'))..writeAsStringSync('x');
    expect((await DiscImage.look(small.path)).drive, isFalse);
  });

  test('the menu offers what fits the selection and the system', () async {
    List<String> offered(Set<String> names) {
      app.pane.selected
        ..clear()
        ..addAll(names.map((n) => p.join(tmp.path, n)));
      return [for (final a in burnActions(app.pane)) a.$1];
    }

    image('a.iso');
    File(p.join(tmp.path, 'b.txt')).writeAsStringSync('x');
    Directory(p.join(tmp.path, 'c.iso')).createSync();
    await app.pane.go(null, tmp.path);
    expect(offered({'a.iso'}), [tb('burnImage'), tb('writeImage')]);
    expect(offered({'b.txt'}), [tb('burnFiles')]);
    expect(offered({'c.iso'}), [tb('burnFiles')]);
    expect(offered({'a.iso', 'b.txt'}), [tb('burnFiles')]);
    Burn.discs = false;
    expect(offered({'a.iso'}), [tb('writeImage')]);
    expect(offered({'b.txt'}), isEmpty);
    await app.pane.go(null, '');
  });

  testWidgets('a drive is chosen by hand, and confirmed anew when it changes', (t) async {
    final e = image('linux.iso');
    answers['burnTargets'] = [drive('1', 'SanDisk Ultra', 32000000000, ['E:\\']), drive('2', 'WD Elements', 2000000000000, ['F:\\'])];
    answers['writeImage'] = {'state': 'ok', 'why': ''};
    app.volumes = [Volume('E:\\', 'HOLIDAY (E:)', 10737418240, 32000000000)];
    await open(t, (c) => writeDrive(c, e));
    expect(find.textContaining('HOLIDAY (E:): ${tr('freeOf', ['10.0 GB', '29.8 GB'])}'), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_checked), findsNothing);
    await wait(t, 7);
    expect(button(t).onPressed, isNull);

    await t.tap(find.textContaining('SanDisk'));
    await wait(t, 6);
    expect(button(t).onPressed, isNull, reason: 'not ticked');
    await t.tap(find.text(tb('driveSure', ['SanDisk Ultra (E:)'])));
    await t.pump();
    expect(button(t).onPressed, isNotNull);

    await t.tap(find.textContaining('WD Elements'));
    await t.pump();
    expect(button(t).onPressed, isNull);
    expect(find.text(tb('driveLarge')), findsOneWidget);
    await t.tap(find.text(tb('driveSure', ['WD Elements (F:)'])));
    await wait(t, 3);
    expect(button(t).onPressed, isNull, reason: 'the wait starts over');
    await t.tap(find.textContaining('SanDisk'));
    await t.pump();
    await t.tap(find.text(tb('driveSure', ['SanDisk Ultra (E:)'])));
    await wait(t, 6);
    // Enter still means no.
    expect(calls.where((c) => c.method == 'writeImage'), isEmpty);
    await t.tap(find.byType(FilledButton));
    await settle(t, () => find.text(tb('doneDrive', ['SanDisk Ultra'])).evaluate().isNotEmpty);
    final a = calls.singleWhere((c) => c.method == 'writeImage').arguments as Map;
    expect([a['device'], a['id'], a['path'], a['check']], ['1', 'SanDisk Ultra|32000000000', e.path, true]);
    expect(find.text(tb('doneDrive', ['SanDisk Ultra'])), findsOneWidget);
    final log = await t.runAsync(() => DeleteLog(tmp.path).read());
    expect(log!.single.paths, [tb('whole', ['SanDisk Ultra (E:)'])]);
    expect(log.single.finished, isTrue);
  });

  testWidgets('drives that cannot take the image cannot be chosen', (t) async {
    final e = image('linux.iso', boot: false);
    answers['burnTargets'] = [drive('1', 'Tiny', 40000), drive('2', 'Source', 32000000000, [tmp.path])];
    await open(t, (c) => writeDrive(c, e));
    expect(find.textContaining(tb('holdsImage')), findsOneWidget);
    expect(find.text(tb('notBoot')), findsOneWidget);
    for (final n in ['Tiny', 'Source']) {
      await t.tap(find.textContaining(n), warnIfMissed: false);
    }
    await wait(t, 6);
    expect(find.byIcon(Icons.radio_button_checked), findsNothing);
    expect(button(t).onPressed, isNull);
  });

  testWidgets('the files of a Windows image go on the drive', (t) async {
    final f = File(p.join(tmp.path, 'windows.iso'))..writeAsBytesSync(gzip.decode(File('test/data/windows.iso.gz').readAsBytesSync()));
    final e = Entry(f.path, 'windows.iso', false, f.lengthSync(), 0);
    answers['burnTargets'] = [drive('1', 'Tiny', 2000000), drive('2', 'Stick', 0)];
    answers['burnSize'] = 8000000000;
    answers['writeImage'] = {'state': 'ok', 'why': ''};
    await open(t, (c) => writeDrive(c, e));
    expect(find.text(tb('asFiles')), findsOneWidget);
    expect(find.text(tb('notBoot')), findsNothing);
    await t.tap(find.textContaining('Tiny'), warnIfMissed: false);
    await t.pump();
    expect(find.byIcon(Icons.radio_button_checked), findsNothing);
    await t.tap(find.textContaining('Stick'));
    await t.pump();
    await t.tap(find.text(tb('driveSure', ['Stick'])));
    await wait(t, 6);
    await t.tap(find.byType(FilledButton));
    await settle(t, () => find.text(tb('startHint')).evaluate().isNotEmpty);
    final a = calls.singleWhere((c) => c.method == 'writeImage').arguments as Map;
    expect([a['path'], p.basename(a['layout'] as String)], [e.path, 'files.map']);
    expect(File(a['layout'] as String).existsSync(), isFalse, reason: 'it is cleared away');
    expect(find.text(tb('startHint')), findsOneWidget);
  });

  testWidgets('progress is shown, and stopping says what is left', (t) async {
    final e = image('linux.iso');
    final end = Completer<Map<String, Object?>>();
    answers['burnTargets'] = [drive('1', 'Stick', 32000000000)];
    answers['writeImage'] = end.future;
    await open(t, (c) => writeDrive(c, e));
    await t.tap(find.textContaining('Stick'));
    await t.pump();
    await t.tap(find.text(tb('driveSure', ['Stick'])));
    await wait(t, 6);
    await t.tap(find.byType(FilledButton));
    await settle(t, () => calls.any((c) => c.method == 'writeImage'));
    expect(app.burning, isNotNull);
    await messenger.handlePlatformMessage('ingun/native',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('burnProgress', {'phase': 'write', 'part': 0.42})), (_) {});
    expect((app.burning!.phase, app.burning!.part), (BurnPhase.write, 0.42));
    // A second one has to wait.
    unawaited(writeDrive(t.element(find.text('go')), e));
    await settle(t);
    expect(find.byType(DriveDialog), findsNothing);
    app.burning!.cancel();
    expect(calls.last.method, 'burnCancel');
    end.complete({'state': 'cancelled', 'why': ''});
    await settle(t, () => find.text(tb('emptyDrive')).evaluate().isNotEmpty);
    expect(find.text(tb('emptyDrive')), findsOneWidget);
    expect(app.burning, isNull);
  });

  testWidgets('files go to a blank disc without a warning', (t) async {
    final d = Directory(p.join(tmp.path, 'Holiday photos in Phuket'))..createSync();
    File(p.join(d.path, 'a.jpg')).writeAsBytesSync(Uint8List(5000));
    answers['burners'] = [burner('DVD+R', blank: true)];
    answers['burnFiles'] = {'state': 'failed', 'why': 'No power'};
    await open(t, (c) => burnDisc(c, [Entry(d.path, p.basename(d.path), true, 0, 0)]));
    expect(find.text(tb('contents', ['1', '4.9 KB'])), findsOneWidget);
    expect(find.text(tb('eraseWarn')), findsNothing);
    await t.tap(find.text(tb('start')));
    await settle(t, () => find.textContaining('No power').evaluate().isNotEmpty);
    final a = calls.singleWhere((c) => c.method == 'burnFiles').arguments as Map;
    expect([a['paths'], a['name'], a['erase'], a['big']], [[d.path], 'Holiday photos i', false, false]);
    expect(find.textContaining('No power'), findsOneWidget);
    expect(find.textContaining(tb('nothing')), findsOneWidget);
  });

  testWidgets('a disc with something on it is erased only after a tick and a wait', (t) async {
    final e = image('a.iso');
    answers['burners'] = [burner('DVD-R'), burner('DVD+RW', erasable: true)];
    answers['burnImage'] = {'state': 'ok', 'why': ''};
    await open(t, (c) => burnDisc(c, [e], image: true));
    await wait(t, 6);
    expect(find.text(tb('notErasable', ['DVD-R'])), findsOneWidget);
    expect(button(t).onPressed, isNull);
    await t.tap(find.text('ASUS DRW (DVD+RW)'));
    await t.pump();
    await t.tap(find.text(tb('discSure')));
    await t.pump();
    expect(button(t).onPressed, isNull);
    await wait(t, 6);
    await t.tap(find.byType(FilledButton));
    await settle(t, () => find.text(tb('doneDisc')).evaluate().isNotEmpty);
    expect((calls.singleWhere((c) => c.method == 'burnImage').arguments as Map)['erase'], isTrue);
    expect(find.text(tb('doneDisc')), findsOneWidget);
  });

  testWidgets('what is no disc or does not fit is not burned', (t) async {
    answers['burners'] = [burner('CD-R', blank: true, size: 10000)];
    await open(t, (c) => burnDisc(c, [image('a.img', disc: false)], image: true));
    expect(find.text(tb('notDisc')), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsNWidgets(2));
    expect(button(t).onPressed, isNull);
  });

  test('all languages have every text and its blanks', () {
    final blanks = RegExp(r'\{\d\}');
    Set<String?> of(String s) => {for (final m in blanks.allMatches(s)) m[0]};
    expect(burnStrings.keys, unorderedEquals(languageNames.keys));
    for (final l in burnStrings.entries) {
      expect(l.value.keys, burnStrings['en']!.keys);
      for (final e in burnStrings['en']!.entries) {
        expect(of(l.value[e.key] ?? ''), of(e.value), reason: '${l.key} ${e.key}');
      }
    }
  });
}
