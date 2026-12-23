import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/home.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a new tab shows in the sidebar at once', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ingun/native'), (c) async => c.method == 'hasStorageAccess' ? true : null);
    addTearDown(t.view.reset);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1200, 800);
    final tmp = Directory.systemTemp.createTempSync('ingun');
    app = AppState(tmp.path)..language = 'en';
    app.workspaces.add(Workspace('t', [app.freshTab()]));
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const HomePage()));
    await t.pump(const Duration(seconds: 1));
    int tabs() => find.byTooltip(tr('closeTab')).evaluate().length;
    final before = tabs();
    app.openTab();
    await t.pump(const Duration(seconds: 1));
    expect((before, tabs()), (1, 2));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
