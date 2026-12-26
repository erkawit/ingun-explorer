import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/native.dart';
import 'package:ingun_explorer/core/search.dart';
import 'package:ingun_explorer/core/transfer.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/eject.dart';
import 'package:ingun_explorer/ui/eject_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String usb, second;
  late Map<String, Object?> answer;
  late List<MethodCall> calls;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('ingun');
    usb = p.join(tmp.path, 'usb');
    second = p.join(tmp.path, 'usb2');
    for (final d in [usb, p.join(usb, 'photos'), second, p.join(tmp.path, 'data')]) {
      Directory(d).createSync();
    }
    answer = {'state': 'ok'};
    calls = [];
    Native.supported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async {
      if (c.method != 'eject' && c.method != 'disconnect') return null;
      calls.add(c);
      return answer;
    });
    app = AppState(p.join(tmp.path, 'data'))..language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab(), app.freshTab()]));
    app.volumes = [
      Volume(usb, 'STICK', 1, 2, removable: true, disk: '3'),
      Volume(second, 'PART2', 1, 2, removable: true, disk: '3'),
    ];
  });
  tearDown(() async {
    for (final t in app.ws.tabs) {
      await t.left.release();
    }
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may hold a watched folder a moment longer.
    }
  });

  Pane first() => app.ws.tabs[0].left;
  Pane other() => app.ws.tabs[1].left;

  test('tabs on any part of an ejected disk go to the start page', () async {
    await first().go(null, p.join(usb, 'photos'));
    await other().go(null, second);
    final r = await app.eject(app.volumes.first);
    expect(r.state, EjectState.ok);
    expect((calls.single.arguments as Map)['path'], usb);
    expect([first().isHome, other().isHome], [true, true]);
    expect(app.ejecting, isEmpty);
  });

  test('a drive in use stays open and is still watched', () async {
    answer = {'state': 'busy', 'by': 'Preview'};
    await first().go(null, usb);
    final r = await app.eject(app.volumes.first);
    expect((r.state, r.by), (EjectState.busy, 'Preview'));
    expect(first().path, usb);
    File(p.join(usb, 'new.txt')).writeAsStringSync('x');
    for (var i = 0; i < 50 && !first().entries.any((e) => e.name == 'new.txt'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(first().entries.map((e) => e.name), contains('new.txt'));
  });

  test('nothing is ejected while files are copied to or from it', () async {
    Entry f(String path) => Entry(path, p.basename(path), false, 1, 0);
    TransferJob job(String from, String to) =>
        TransferJob(JobSpec(sources: [f(from)], from: null, to: null, destDir: to, move: false), 't');
    for (final j in [job(p.join(second, 'a'), tmp.path), job(p.join(tmp.path, 'a'), p.join(usb, 'photos'))]) {
      app.jobs
        ..clear()
        ..add(j);
      expect((await app.eject(app.volumes.first)).state, EjectState.copying);
    }
    expect(calls, isEmpty);
    // A folder whose name only begins the same is somewhere else.
    app.jobs
      ..clear()
      ..add(job(p.join(tmp.path, 'usb-old', 'a'), tmp.path));
    expect((await app.eject(app.volumes.first)).state, EjectState.ok);
  });

  test('a drive that was pulled out takes its tabs along, others stay', () async {
    await first().go(null, usb);
    await other().go(null, p.join(tmp.path, 'data'));
    await app.volumesChanged();
    expect(first().isHome, isTrue);
    expect(other().path, p.join(tmp.path, 'data'));
  });

  test('disconnecting closes a connection but keeps it', () async {
    final c = ConnSpec(id: 'nas', kind: ConnKind.smb, name: 'NAS', host: '127.0.0.1');
    app.connections.add(c);
    expect(app.connected(c), isFalse);
    app.vfs(c);
    first().conn = c;
    first().path = '/photos';
    expect(app.connected(c), isTrue);
    app.jobs.add(TransferJob(JobSpec(sources: const [], from: c, to: null, destDir: tmp.path, move: false), 't'));
    expect(await app.disconnect(c), isFalse);
    expect(app.connected(c), isTrue);
    app.jobs.clear();
    expect(await app.disconnect(c), isTrue);
    expect([app.connected(c), first().isHome, app.connections.contains(c)], [false, true, true]);
  });

  test('the search lets go of a drive and takes it back', () async {
    final s = SearchService();
    File(p.join(usb, 'holiday.jpg')).writeAsStringSync('x');
    await s.start([usb], p.join(tmp.path, 'data', 'names'));
    for (var i = 0; i < 100 && (!s.ready || s.building); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final w = Stopwatch()..start();
    await s.release([usb]);
    expect(w.elapsed, lessThan(const Duration(seconds: 2)));
    if (Platform.isWindows) {
      // A watched folder cannot be renamed there.
      Directory(usb).renameSync('$usb-moved');
      Directory('$usb-moved').renameSync(usb);
    }
    s.resume([usb]);
    expect((await s.query(const Ask('holiday'))).total, 1);
    s.stop();
  });

  testWidgets('the button ejects and says what happened', (t) async {
    final said = <String>[];
    final sub = app.messages.stream.listen(said.add);
    answer = {'state': 'busy', 'by': 'Word'};
    await t.pumpWidget(MaterialApp(home: Scaffold(body: EjectButton(Volume('/none', 'STICK', 0, 0, removable: true)))));
    await t.tap(find.byIcon(Icons.eject));
    await t.pump();
    await t.pump();
    expect(said.single, 'Word is still using STICK. Close it, then try again.');
    unawaited(sub.cancel());
  });

  test('all languages have every text and its blanks', () {
    final blanks = RegExp(r'\{\d\}');
    Set<String?> of(String s) => {for (final m in blanks.allMatches(s)) m[0]};
    expect(ejectStrings.keys, unorderedEquals(languageNames.keys));
    for (final l in ejectStrings.entries) {
      for (final e in ejectStrings['en']!.entries) {
        expect(of(l.value[e.key] ?? ''), of(e.value), reason: '${l.key} ${e.key}');
      }
    }
  });
}
