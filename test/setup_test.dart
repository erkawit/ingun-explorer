import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/setup/install.dart';
import 'package:ingun_explorer/setup/setup_page.dart';
import 'package:ingun_explorer/setup/text.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

class _Fake extends PretendInstaller {
  bool fail = false;
  @override
  Future<void> run(void Function(double) progress) async {
    progress(0.5);
    if (fail) throw Exception('Disk full');
  }
}

void main() {
  // The test font is far wider than real text, so measure with a real one.
  setUpAll(() async {
    final f = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    await (FontLoader('Anuphan')..addFont(File('assets/fonts/Anuphan-Regular.ttf').readAsBytes().then(ByteData.sublistView))).load();
    await (FontLoader('Roboto')..addFont(f.readAsBytes().then(ByteData.sublistView))).load();
  });
  setUp(() => app = AppState('/nowhere'));

  test('the installer speaks every language', () {
    expect(setupText.keys, languageNames.keys);
    for (final t in setupText.values) {
      expect(t.values.every((s) => s.trim().isNotEmpty), isTrue);
    }
  });

  test('the setup program tells where to install', () {
    final i = WindowsInstaller(['--setup', r'--exe=C:\a b\s.exe', r'--dir=D:\โปรแกรม\IngUn', '--old=1', '--all=0']);
    expect((i.folder, i.updating, i.everyone), (r'D:\โปรแกรม\IngUn', true, false));
  });

  for (final lang in languageNames.keys) {
    testWidgets('fits the window in $lang, and recovers from a failure', (t) async {
      t.view.physicalSize = SetupPage.size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      app.language = lang;
      final fake = _Fake()..fail = true;
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: SetupPage(fake)));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
      }

      for (var i = 0; i < 24; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await t.tap(find.text(st('options')));
      await settle();
      await t.tap(find.text(st('install')));
      await settle();
      expect(find.text('Disk full'), findsOneWidget);
      fake.fail = false;
      await t.tap(find.text(tr('retry')));
      await settle();
      expect(find.text(st('ready')), findsOneWidget);
      expect(find.text(st('launch')), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
