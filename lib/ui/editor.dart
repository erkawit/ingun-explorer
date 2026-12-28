import 'package:material_ui/material_ui.dart';

import '../core/editor.dart';
import '../core/share/handoff.dart';
import '../i18n.dart';
import '../state.dart';
import 'dialogs.dart';
import 'editor_text.dart';
import 'pane.dart';
import 'share.dart';

export 'editor_text.dart' show tx;

/// Works on every system the editor has a version for.
const _site = 'https://ingun-text-editor.vercel.app/';

Future<void> showMissingEditor(BuildContext context) => showMissingApp(context, editorName, _site);

/// Switching it on without the editor would change nothing, so that leads to
/// where to get it.
Future<void> setEditor(BuildContext context, bool on) async {
  if (on && !await Handoff.hasEditor()) {
    if (context.mounted) await showMissingEditor(context);
    return;
  }
  app.change(() => app.editor = on);
}

/// New files are made on this device only: the editor cannot save to a server.
bool canCreateFile(Pane pane) => app.editor && !pane.isHome && pane.conn == null;

/// Asks which kind of file to create in [pane], then its name, and opens it.
Future<void> showNewFileMenu(BuildContext context, Pane pane, Offset at) async {
  final faint = Theme.of(context).colorScheme.onSurfaceVariant;
  PopupMenuItem<String> item(String label, String ext, String hint) => PopupMenuItem(
        value: ext,
        height: touchUi ? 46 : 34,
        child: Row(children: [
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(hint, style: TextStyle(fontSize: 12, color: faint)),
        ]),
      );
  final ext = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
    items: [
      item(tx('text'), 'txt', '.txt'),
      for (final (name, ext) in newFileTypes) item(name, ext, '.$ext'),
      const PopupMenuDivider(),
      item(tx('other'), '', ''),
    ],
  );
  if (ext == null || !context.mounted) return;
  // Before asking for a name, so that no empty file is left behind.
  if (!await Handoff.hasEditor()) {
    if (context.mounted) await showMissingEditor(context);
    return;
  }
  if (!context.mounted) return;
  final end = ext.isEmpty ? '.txt' : '.$ext';
  final taken = {for (final e in pane.entries) e.name.toLowerCase()};
  var name = 'untitled$end';
  for (var i = 2; taken.contains(name); i++) {
    name = 'untitled $i$end';
  }
  // For another type it is the extension that gets typed over.
  final n = await askName(context, tx('newFile'), name, file: ext.isNotEmpty);
  if (n == null) return;
  final path = await app.newFile(pane, n);
  if (path != null && !await Handoff.edit(path)) app.say(tr('cannotOpen'));
}
