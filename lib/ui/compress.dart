import 'package:material_ui/material_ui.dart';

import '../core/share/handoff.dart';
import '../core/vfs.dart';
import '../state.dart';
import 'compress_text.dart';
import 'pane.dart';
import 'share.dart';

const _releases = 'https://github.com/erkawit/ingun-compress/releases';

/// Hands [items], which are on this device, to IngUn Compress. A menu of its
/// own, because the one it opens from is as tall as a small screen.
Future<void> showCompressMenu(BuildContext context, List<Entry> items, Offset at) async {
  final faint = Theme.of(context).colorScheme.onSurfaceVariant;
  final task = await showMenu<CompressTask>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
    items: [
      for (final x in compressTasks(items))
        PopupMenuItem(
          value: x,
          height: touchUi ? 46 : 34,
          child: Row(children: [
            Icon(
                switch (x) {
                  CompressTask.compress => Icons.compress,
                  CompressTask.extract => Icons.unarchive_outlined,
                  CompressTask.open => Icons.open_in_new,
                },
                size: 18,
                color: faint),
            const SizedBox(width: 12),
            Expanded(child: Text(tc(x.name), maxLines: 2, overflow: TextOverflow.ellipsis)),
          ]),
        ),
    ],
  );
  if (task == null) return;
  final answer = await Handoff.compress(task, [for (final e in items) e.path]);
  if (answer == CompressAnswer.tooMany) app.say(tc('tooMany'));
  if (answer == CompressAnswer.missing && context.mounted) await showMissingApp(context, 'IngUn Compress', _releases);
}
