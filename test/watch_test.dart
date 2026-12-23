import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/state.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String a, b;

  setUp(() {
    // The long name: a short one on Windows is another path to the app.
    tmp = Directory(Directory.systemTemp.createTempSync('ingun').resolveSymbolicLinksSync());
    a = p.join(tmp.path, 'a');
    b = p.join(tmp.path, 'b');
    Directory(a).createSync();
    Directory(b).createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (_) async => null);
    app = AppState(p.join(tmp.path, 'data'))..workspaces.add(Workspace('t', []));
    Directory(app.dataDir).createSync();
    app.workspaces.single.tabs.add(app.freshTab());
  });

  /// Makes a file in [a] and tells which of [panes] never show it.
  Future<int> missed(List<Pane> panes, String name) async {
    File(p.join(a, name)).writeAsStringSync('x');
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (panes.every((x) => x.entries.any((e) => e.name == name))) return 0;
    }
    return panes.where((x) => !x.entries.any((e) => e.name == name)).length;
  }

  Future<void> done(List<Pane> panes) async {
    for (final x in panes) {
      x.dispose();
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a folder that was being watched.
    }
  }

  test('a file made while a folder is being read shows up', () async {
    // Enough of them for the reading to take a while.
    for (var i = 0; i < 3000; i++) {
      File(p.join(a, 'old-$i')).createSync();
    }
    final panes = [Pane(null, a), Pane(null, a)];
    await Future.wait([for (final x in panes) x.refresh()]);
    var lost = 0;
    for (var i = 0; i < 15; i++) {
      for (final x in panes) {
        unawaited(x.refresh(quiet: true));
      }
      await Future<void>.delayed(Duration(milliseconds: i * 6));
      lost += await missed(panes, 'while-$i');
    }
    await done(panes);
    expect(lost, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a folder is still watched after going away and back', () async {
    final panes = [Pane(null, a), Pane(null, a)];
    var lost = 0;
    for (var i = 0; i < 15; i++) {
      for (final x in panes) {
        await x.go(null, b);
        await x.go(null, a);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      lost += await missed(panes, 'back-$i');
    }
    await done(panes);
    expect(lost, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
