import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/delete_log.dart';
import '../core/natural.dart';
import '../core/trash.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'delete_text.dart';
import 'theme.dart';

/// How long the button of a permanent delete stays locked.
const deleteWait = 5;

String get _binName => tr(Platform.isWindows ? 'recycleBin' : 'trash');
String get toTrashLabel => td('toTrash', [_binName]);

/// Whether what is selected in [pane] can go to a bin at all.
bool canTrash(Pane pane) => pane.conn == null && pane.selection.every((e) => Trash.has(e.path));

/// Asks first, then moves the selection to the bin, or deletes it for good when
/// [forever] is set or the place has no bin.
Future<void> confirmDelete(BuildContext context, Pane pane, {bool forever = false}) async {
  final items = pane.selection;
  if (items.isEmpty) return;
  final bin = canTrash(pane);
  if (!forever && bin) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(items.length == 1 ? td('askOne', [items.first.name, _binName]) : td('askMany', ['${items.length}', _binName]),
            maxLines: 5, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
          FilledButton(autofocus: true, onPressed: () => Navigator.pop(c, true), child: Text(toTrashLabel)),
        ],
      ),
    );
    if (ok == true) await app.delete(pane, items);
    return;
  }
  final conn = pane.conn;
  await deleteForever(
    context,
    items,
    from: conn == null ? pane.path : '${conn.label}: ${pane.path}',
    place: conn?.label ?? '',
    local: conn == null,
    why: bin ? null : td(conn == null ? 'noBinDrive' : 'noBinServer'),
    run: () => app.delete(pane, items, forever: true),
  );
}

/// Warns in detail, records the confirmation on this device, then calls [run],
/// which returns what went wrong. [paths] are the names to record when they
/// differ from where the items are now, as in the app's own trash.
Future<bool> deleteForever(
  BuildContext context,
  List<Entry> items, {
  required String from,
  String place = '',
  bool local = true,
  String? why,
  List<String>? paths,
  required Future<String?> Function() run,
}) async {
  final size = await showDialog<DeleteSize>(
      context: context, builder: (_) => ForeverDialog(items: items, from: from, local: local, why: why));
  if (size == null) return false;
  final log = DeleteLog(app.dataDir);
  int? id;
  try {
    id = await log.confirmed(paths ?? [for (final e in items) e.path], place: place, bytes: size.known ? size.bytes : null);
  } catch (e) {
    // A full disk must not stop someone from making room on it.
    app.say(describeError(e));
  }
  final error = await run();
  if (id != null) {
    try {
      await log.finished(id, error);
    } catch (e) {
      app.say(describeError(e));
    }
  }
  return true;
}

/// What a delete takes with it.
class DeleteSize {
  int files = 0, folders = 0, bytes = 0;

  /// Counting ended, and nothing refused to be counted.
  bool known = false;
}

class ForeverDialog extends StatefulWidget {
  const ForeverDialog({super.key, required this.items, required this.from, this.local = true, this.why});
  final List<Entry> items;
  final String from;
  final bool local;

  /// Why the bin is no choice here.
  final String? why;
  @override
  State<ForeverDialog> createState() => _ForeverDialogState();
}

class _ForeverDialogState extends State<ForeverDialog> {
  int _left = deleteWait;
  bool _sure = false, _counting = false, _missed = false;
  final _size = DeleteSize();
  late final bool _folders = widget.items.any((e) => e.isDir);
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
    for (final e in widget.items) {
      if (!e.isDir) _size.bytes += e.size;
    }
    if (widget.local && _folders) {
      _counting = true;
      unawaited(_count());
    } else {
      _size.known = !_folders;
    }
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  /// Looks inside the folders for as long as the window is open.
  Future<void> _count() async {
    final shown = Stopwatch()..start();
    for (final d in widget.items.where((e) => e.isDir)) {
      // Deleting a link leaves what it points to.
      if (await FileSystemEntity.isLink(d.path)) continue;
      final inside = Directory(d.path).list(recursive: true, followLinks: false).handleError((_) => _missed = true);
      await for (final e in inside) {
        if (!mounted) return;
        if (e is Directory) {
          _size.folders++;
        } else {
          _size.files++;
          if (e is File) {
            final s = await e.stat();
            if (s.size > 0) _size.bytes += s.size;
          }
        }
        if (shown.elapsedMilliseconds > 250 && mounted) {
          shown.reset();
          setState(() {});
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _counting = false;
      _size.known = !_missed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = widget.items;
    final ready = _sure && _left <= 0;
    final faint = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 17, color: cs.error)),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
          ]),
        );
    final inside = td('inside', ['${_size.files}', '${_size.folders}', '${_missed ? '≥ ' : ''}${formatSize(_size.bytes)}']);
    return AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, size: 34, color: cs.error),
      title: Text(tr('confirmDelete', ['${items.length}'])),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(8), border: Border.all(color: cs.outlineVariant)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final e in items.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(children: [
                    Icon(iconFor(e, cs).$1, size: 18, color: iconFor(e, cs).$2),
                    const SizedBox(width: 8),
                    Expanded(child: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
                    if (!e.isDir) Text(formatSize(e.size), style: faint),
                  ]),
                ),
              if (items.length > 5) Padding(padding: const EdgeInsets.only(bottom: 5), child: Text(td('more', ['${items.length - 5}']))),
              Text(td('from', [widget.from]), style: faint),
              if (_folders) Text(!widget.local ? td('insideServer') : _counting ? '${td('counting')}\n$inside' : inside, style: faint),
            ]),
          ),
          const SizedBox(height: 6),
          if (widget.why != null) line(Icons.info_outline, widget.why!),
          line(Icons.warning_amber_rounded, td('warn')),
          line(Icons.fact_check_outlined, td('check')),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: cs.error,
            checkColor: cs.onError,
            title: Text(td('understand'), style: const TextStyle(fontWeight: FontWeight.w600)),
            value: _sure,
            onChanged: (v) => setState(() => _sure = v!),
          ),
          Text(td('kept'), style: faint),
        ]),
      ),
      actions: [
        // Enter means no here.
        TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
          onPressed: ready ? () => Navigator.pop(context, _size) : null,
          child: Text('${tr('deleteForever')}${_left > 0 ? ' ($_left)' : ''}'),
        ),
      ],
    );
  }
}

/// The record of confirmed permanent deletes, newest first.
Future<void> showDeleteLog(BuildContext context) async {
  List<DeleteRecord> all;
  try {
    all = await DeleteLog(app.dataDir).read();
  } catch (e) {
    app.say(describeError(e));
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) {
      final cs = Theme.of(c).colorScheme;
      final faint = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
      return AlertDialog(
        title: Text(td('log')),
        content: SizedBox(
          width: 520,
          height: 420,
          child: all.isEmpty
              ? Center(child: Text(td('logEmpty')))
              : ListView.builder(
                  itemCount: all.length,
                  itemBuilder: (_, i) {
                    final r = all[i];
                    final name = r.paths.isEmpty ? '' : p.basename(r.paths.first);
                    final result = r.error != null ? td('logFailed', [r.error!]) : td(r.finished ? 'logOk' : 'logOpen');
                    return ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      shape: const Border(),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      title: Text(r.count > 1 ? '$name  ${td('more', ['${r.count - 1}'])}' : name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          [formatDate(r.when), if (r.place.isNotEmpty) r.place, if (r.bytes != null) formatSize(r.bytes!), result].join('  ·  '),
                          style: r.error == null ? faint : faint.copyWith(color: cs.error)),
                      children: [
                        for (final x in r.paths) Padding(padding: const EdgeInsets.only(bottom: 4), child: SelectableText(x, style: faint)),
                        if (r.count > r.paths.length) Text(td('more', ['${r.count - r.paths.length}']), style: faint),
                      ],
                    );
                  },
                ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('close')))],
      );
    },
  );
}
