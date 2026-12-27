import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/lan_scan.dart';
import 'package:ingun_explorer/core/peer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/lan.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/dialogs.dart';
import 'package:ingun_explorer/ui/lan_scan.dart';
import 'package:ingun_explorer/ui/lan_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ingun');
    app = AppState(p.join(tmp.path, 'data'))..workspaces.add(Workspace('t', []));
    app
      ..language = 'th'
      ..deviceName = 'MY-PC';
    Directory(app.dataDir).createSync();
    app.workspaces.single.tabs.add(app.freshTab());
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> real(WidgetTester t, bool Function() until) async {
    for (var i = 0; i < 200 && !until(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump();
    }
    expect(until(), isTrue);
  }

  Future<void> open(WidgetTester t, Widget dialog) async {
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showDialog<void>(context: c, builder: (_) => dialog), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await t.pump();
  }

  for (final size in const [Size(1200, 800), Size(390, 800)]) {
    testWidgets('the scan knows this device, ${size.width.round()} wide', (t) async {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ranges = await t.runAsync(ownRanges), own = await t.runAsync(localAddresses);
      if (ranges!.isEmpty) return markTestSkipped('no network here');
      final here = own!.where(parseRange(ranges.first, own)!.contains).toList();
      await open(t, const LanScanDialog());
      // Its network and address are there before anything is pressed.
      await real(t, () => find.text('${tl('me')}: ${here.join(', ')}').evaluate().isNotEmpty);
      expect(find.text(ranges.first), findsOneWidget);

      await t.tap(find.text(tl('start')));
      await real(t, () => lan.running && find.text('MY-PC').evaluate().isNotEmpty);
      expect(find.text(tl('me')), findsNWidgets(here.length));
      final me = lan.devices.where((d) => d.self);
      expect([for (final d in me) d.ip], unorderedEquals(here));
      expect(me.every((d) => d.ports.isEmpty), true);
      lan.stop();
      await t.pumpWidget(const SizedBox());
      // What was under way ends in its own time, on both clocks.
      for (var i = 0; i < 30; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await t.pump(const Duration(seconds: 1));
      }
    });
  }

  testWidgets('no connection from this device to itself', (t) async {
    final own = (await t.runAsync(localAddresses))!;
    if (own.isEmpty) return markTestSkipped('no network here');
    await open(t, ConnectionDialog(host: own.first, kind: ConnKind.peer));
    await t.tap(find.text(tr('connect')));
    await real(t, () => find.text(tr('ownAddress')).evaluate().isNotEmpty);
    expect(app.connections, isEmpty);
  });

  test('addresses that lead back here', () async {
    for (final ip in await localAddresses()) {
      expect(await isThisDevice(' $ip ', 42042), true);
    }
    expect(await isThisDevice('192.0.2.1', 42042), false);
    expect(await isThisDevice('127.0.0.1', 42042, sharedPort: 42042), true);
    // A tunnel to another device.
    expect(await isThisDevice('localhost', 5000, sharedPort: 42042), false);
  });
}
