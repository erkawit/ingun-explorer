import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/drives.dart';
import 'package:ingun_explorer/core/smb.dart';
import 'package:ingun_explorer/core/vfs.dart';
import 'package:ingun_explorer/i18n.dart';
import 'package:ingun_explorer/state.dart';
import 'package:ingun_explorer/ui/dialogs.dart';
import 'package:ingun_explorer/ui/drives.dart';
import 'package:ingun_explorer/ui/drives_text.dart';
import 'package:ingun_explorer/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

final spec = ConnSpec(id: 's', kind: ConnKind.smb, host: '192.168.1.20');

class FakeServer extends SmbVfs {
  FakeServer({this.shares = const [], this.error}) : super(spec);
  final List<(String, String)> shares;
  final String? error;

  @override
  Future<List<(String, String)>> disks() async => error == null ? shares : throw VfsException(error!);
  @override
  Future<bool> opens(String path) async => !path.contains('locked') && path != r'/D$';
  @override
  Future<List<Entry>> list(String path) async => [
        Entry('$path/Sub', 'Sub', true, 0, 0),
        Entry('$path/.git', '.git', true, 0, 0, hidden: true),
        Entry('$path/a.txt', 'a.txt', false, 1, 0),
      ];
}

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ingun');
    app = AppState(tmp.path)..language = 'en';
    app.workspaces.add(Workspace('IngUn', [app.freshTab()]));
  });
  tearDown(() => tmp.delete(recursive: true));

  test('a connection is named after the drive, unless a person named it', () {
    expect(connectionName('', 'nas', '/', '/photos'), 'photos (nas)');
    expect(connectionName('', 'nas', '/', r'/c$'), 'C: (nas)');
    expect(connectionName('NAS', 'NAS', '/', '/photos'), 'photos (NAS)');
    expect(connectionName('Work', 'nas', '/', '/photos'), 'Work');
    expect(connectionName('photos (nas)', 'nas', '/photos', '/a/b'), 'b (nas)');
    expect(connectionName('photos (nas)', 'nas', '/photos', '/'), 'nas');
    expect(connectionName('', 'nas', '/', '/'), '');
  });

  test('every language has all the texts, with the same places to fill', () {
    expect(driveStrings.keys, languageNames.keys);
    for (final l in driveStrings.values) {
      expect(l.keys, driveStrings['en']!.keys);
      for (final k in l.keys) {
        expect(l[k]!.contains('{0}'), driveStrings['en']![k]!.contains('{0}'), reason: '$k: ${l[k]}');
      }
    }
  });

  Future<BuildContext> show(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(360, 740)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late BuildContext at;
    await t.pumpWidget(MaterialApp(
        key: ValueKey(app.language),
        theme: buildTheme(Brightness.light),
        home: Scaffold(body: Builder(builder: (c) {
          at = c;
          return const SizedBox.expand();
        }))));
    return at;
  }

  testWidgets('one press picks a drive; closed ones cannot be picked', (t) async {
    final at = await show(t);
    String? picked;
    Future<void> open() async {
      picked = null;
      showDialog<String>(
              context: at,
              builder: (_) => DrivePicker(
                  spec: spec, vfs: FakeServer(shares: const [('photos', 'Family'), ('locked', ''), (r'C$', ''), (r'D$', ''), (r'ADMIN$', ''), (r'print$', '')])))
          .then((p) => picked = p)
          .ignore();
      await t.pumpAndSettle();
    }

    await open();
    expect(find.text('Family'), findsOneWidget);
    expect(find.text('C:'), findsOneWidget);
    for (final n in ['D:', r'ADMIN$', r'print$']) {
      expect(find.text(n), findsNothing);
    }
    await t.tap(find.text('locked'));
    await t.pumpAndSettle();
    expect(find.text(td('noAccess')), findsOneWidget);
    await t.tap(find.text('photos'));
    await t.pumpAndSettle();
    expect(picked, '/photos');

    await open();
    await t.tap(find.byTooltip(td('inside')).first);
    await t.pumpAndSettle();
    expect(find.text('Sub'), findsOneWidget);
    expect(find.text('.git'), findsNothing);
    expect(find.text('a.txt'), findsNothing);
    await t.tap(find.text(td('here')));
    await t.pumpAndSettle();
    expect(picked, '/photos');

    await open();
    await t.tap(find.byTooltip(td('inside')).first);
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.arrow_back));
    await t.pumpAndSettle();
    await t.tap(find.text(td('all')));
    await t.pumpAndSettle();
    expect(picked, '/');
  });

  testWidgets('the windows fit a narrow phone in every language', (t) async {
    for (final lang in languageNames.keys) {
      app.language = lang;
      final at = await show(t);
      for (final s in [
        FakeServer(shares: [for (var i = 0; i < 30; i++) ('A share with quite a long name, number $i', 'And a remark that is longer than the window is wide')]),
        FakeServer(),
        FakeServer(error: 'SMB sign-in failed'),
      ]) {
        showDialog<void>(context: at, builder: (_) => DrivePicker(spec: spec, vfs: s)).ignore();
        await t.pumpAndSettle();
        expect(find.text(td('noneShared')), s.shares.isEmpty ? findsOneWidget : findsNothing);
        Navigator.pop(at);
        await t.pumpAndSettle();
      }
      showDialog<void>(context: at, builder: (_) => const ConnectionDialog(host: '192.168.1.20', kind: ConnKind.smb)).ignore();
      await t.pumpAndSettle();
      expect(find.text(td('find')), findsOneWidget);
      Navigator.pop(at);
      await t.pumpAndSettle();
    }
  });
}
