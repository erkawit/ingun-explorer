// Uses the app on an iPhone simulator the way a person would, and checks the
// parts that only iOS can do. tool/ci/ios_smoke.sh starts it and takes the
// pictures: a file named "want" holds the name of the next one.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/cloudshare.dart';
import 'package:ingun_explorer/core/device_id.dart';
import 'package:ingun_explorer/core/local_fs.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/nearby.dart';
import 'package:ingun_explorer/core/share/handoff.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/trash.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/main.dart' as own;
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/lan_text.dart';
import 'package:ingun_explorer/ui/place_text.dart';
import 'package:material_ui/material_ui.dart' show Icons, ThemeMode;

final _tmp = Directory.systemTemp.path;
final _hand = LiveWidgetController(WidgetsBinding.instance);
final _log = StringBuffer();

Future<void> _wait([int ms = 900]) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _shot(String name) async {
  await _wait();
  final f = File('$_tmp/want')..writeAsStringSync(name);
  for (var i = 0; f.existsSync(); i++) {
    if (i > 1200) throw StateError('Nobody took the picture $name');
    await _wait(100);
  }
}

void _check(String what, bool ok) {
  _log.writeln('${ok ? 'ok  ' : 'FAIL'} $what');
  if (!ok) throw StateError('Failed: $what');
}

Future<void> _tap(Finder f) async {
  for (var i = 0; f.hitTestable().evaluate().isEmpty; i++) {
    if (i > 40) throw StateError('Not on the screen: $f');
    await _wait(100);
  }
  await _hand.tap(f.hitTestable().first);
  await _wait();
}

Future<void> _hold(Finder f) async {
  final g = await _hand.startGesture(_hand.getCenter(f.hitTestable().first));
  await _wait();
  await g.up();
  await _wait();
}

Future<void> _back() async {
  Navigator.of(find.byType(SizedBox).evaluate().last, rootNavigator: true).pop();
  await _wait();
}

Future<void> _looks() async {
  final dir = app.places['downloads']!;
  bool has(String n) => File('$dir/$n').existsSync();
  await _shot('1-home');
  await _tap(find.text(tr('downloads')));
  await _shot('2-files');
  await _hold(find.text('Report 1.pdf'));
  await _shot('3-selected');
  await _tap(find.byTooltip(tr('copy')));
  await _tap(find.text('${tr('paste')} (1)'));
  await _wait(1500);
  _check('copy and paste', has('Report 1 (2).pdf'));
  await app.undo();
  await _wait();
  _check('undo puts the copy in the trash', !has('Report 1 (2).pdf'));
  final bin = await Trash.list();
  _check('the trash knows where it was', bin.any((t) => t.original == '$dir/Report 1 (2).pdf'));
  await Trash.restore(bin.first);
  _check('it comes back', has('Report 1 (2).pdf'));
  app.pane.clearSelection();
  await app.pane.refresh();
  await _wait();
  await _tap(find.byTooltip(tr('more')).at(2));
  await _shot('4-menu');
  await _back();
  app.pane.clearSelection();
  app.pane.selectPath('$dir/sample.pdf');
  await _wait();
  await _tap(find.byTooltip(tr('quickLook')));
  await _wait(2000);
  await _shot('5-preview');
  await _back();
  app.pane.clearSelection();
  await _tap(find.byIcon(Icons.menu));
  await _shot('6-sidebar');
  await _tap(find.text(tr('nearby')));
  await _wait(2000);
  await _shot('7-cloudshare');
  await _back();
  await _tap(find.byTooltip(tr('more')).first);
  await _tap(find.text(tl('scan')));
  await _shot('8-scan');
  await _back();
  app.toggleDual();
  await _shot('9-two-panes');
  app.toggleDual();
  app.change(() => app.theme = ThemeMode.dark);
  await _shot('10-dark');
  app.change(() => app.theme = ThemeMode.system);
}

Future<void> _system() async {
  final dir = app.places['downloads']!;
  _check('one place of our own', app.volumes.length == 1 && app.volumes.first.total > 0);
  _check('thumbnail', (await Native.thumbnail('$dir/cover.png', 200))?.isNotEmpty ?? false);
  final pages = await Native.pdfPages('$dir/sample.pdf');
  _check('PDF pages: ${pages?.length}', pages != null && pages.isNotEmpty);
  _check('PDF page', (await Native.pdfPage('$dir/sample.pdf', 0, 600))?.isNotEmpty ?? false);
  final ms = await Native.ping('127.0.0.1');
  _check('ping: $ms ms', ms != null);
  _check('no answer from nowhere', await Native.ping('192.0.2.1') == null);
  final secret = await Native.protect('ความลับ');
  _check('passwords are kept', secret.isNotEmpty && await Native.unprotect(secret) == 'ความลับ');
  _log.writeln('     name: ${await Native.deviceName()}, network: ${(await NearbyService.wifiAddresses()).length} addresses');

  await app.startSharing();
  _check('IP Transfer is on', app.server != null && await CloudShare.answers(app.server!.port));
  await app.wake();
  _check('and stays on', app.server != null);
  await app.server!.stop();
  await app.wake();
  _check('it is opened again when iOS closed it', app.server != null && await CloudShare.answers(app.server!.port));
  await app.stopSharing();

  // From one device to another, with the encryption and all, on this one.
  final into = Directory('$_tmp/in')..createSync();
  NearbyService make(String n) => NearbyService(id: DeviceId.create(), name: n, system: 'ios', folder: () => into.path);
  final a = make('A'), b = make('B');
  await a.start(beacon: false);
  await b.start(beacon: false);
  final to = (await b.self())..addresses = ['127.0.0.1'];
  final done = Completer<Incoming>();
  b.onOffer = (o) => o.accept();
  b.onIncoming = (i) {
    if (i.done && !done.isCompleted) done.complete(i);
  };
  final e = (await LocalVfs().stat('$dir/Report 1.pdf'))!;
  final c = await a.offer(to, count: 1, first: e.name, bytes: e.size);
  final job = TransferJob(JobSpec(sources: [e], from: null, to: c, destDir: '/', move: false), 'x');
  unawaited(job.run());
  _check('CloudShare sends', (await job.done.future).errors.isEmpty);
  await a.finish(c, complete: true);
  _check('CloudShare receives', !(await done.future).failed && File('${into.path}/Report 1.pdf').lengthSync() == e.size);
  await a.stop();
  await b.stop();
}

Future<void> _step(String step) async {
  final dir = app.places['downloads']!;
  switch (step) {
    case 'looks':
      await _looks();
    case 'system':
      await _system();
    case 'wide':
      await _shot('ipad-1-home');
      app.toggleDual();
      await app.tab.left.go(null, dir);
      await _shot('ipad-2-two-panes');
    // The system's own windows can only be looked at.
    case 'view':
      _check('opens a file', await Native.openFile('$dir/sample.pdf'));
      await _wait(2500);
      await _shot('20-view');
    case 'share':
      _check('shares files', await Handoff.system(['$dir/cover.png', '$dir/sample.pdf']));
      await _wait(3000);
      await _shot('21-share');
    case 'folder':
      await _tap(find.byIcon(Icons.menu)); // it opens where it was left, not at home
      await _tap(find.text(tf('add')));
      await _wait(3000);
      await _shot('22-add-folder');
  }
}

Future<void> main() async {
  final errors = <String>[];
  await own.main(const []);
  final before = FlutterError.onError;
  FlutterError.onError = (d) {
    errors.add('${d.exception}\n${d.stack}');
    before?.call(d);
  };
  // Dart shows no environment variables on iOS, so the step is in a file.
  final step = File('$_tmp/step').readAsStringSync().trim();
  await _wait(3000);
  Object? wrong;
  try {
    await _step(step);
  } catch (e, s) {
    wrong = e;
    _log.writeln('$e\n$s');
    try {
      await _shot('error-$step');
    } catch (_) {}
  }
  for (final e in errors) {
    _log.writeln('ERROR $e');
  }
  final ok = wrong == null && errors.isEmpty;
  File('$_tmp/done.part')
    ..writeAsStringSync(jsonEncode({'ok': ok, 'log': '$_log'}))
    ..renameSync('$_tmp/done');
}
