import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../state.dart';
import '../ui/delete.dart';
import '../ui/dialogs.dart';
import '../ui/preview.dart';

/// The right-click menu while another program chooses files: only what helps
/// to find or name one.
Future<void> showPickMenu(BuildContext context, Pane pane, Offset at) async {
  if (pane.isHome) return;
  final s = pane.selection;
  final faint = Theme.of(context).colorScheme.onSurfaceVariant;
  PopupMenuItem<VoidCallback> item(String label, IconData icon, VoidCallback f, [String keys = '']) => PopupMenuItem(
      value: f,
      height: 34,
      child: Row(children: [
        Icon(icon, size: 18, color: faint),
        const SizedBox(width: 12),
        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        Text(keys, style: TextStyle(fontSize: 12, color: faint)),
      ]));
  final f = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    constraints: const BoxConstraints(minWidth: 240, maxWidth: 340),
    items: [
      if (s.length == 1) ...[
        item(tr('quickLook'), Icons.visibility_outlined, () => quickLook(context, pane), 'Space'),
        item(tr('rename'), Icons.drive_file_rename_outline, () => renameSelection(context, pane), 'F2'),
      ],
      if (s.isNotEmpty) item(toTrashLabel, Icons.delete_outline, () => confirmDelete(context, pane), 'Del'),
      if (s.isNotEmpty) const PopupMenuDivider(),
      item(tr('newFolder'), Icons.create_new_folder_outlined, () => newFolderIn(context, pane), 'Ctrl+Shift+N'),
      item(tr('refresh'), Icons.refresh, pane.refresh, 'F5'),
    ],
  );
  f?.call();
}
