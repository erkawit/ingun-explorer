import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/apps.dart';
import '../core/editor.dart';
import '../core/native.dart';
import '../core/share/handoff.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'open_with_text.dart';
import 'pane.dart';

export 'open_with_text.dart' show to;

class AppIcon extends StatelessWidget {
  const AppIcon({super.key, required this.app, required this.size});
  final AppInfo app;
  final double size;
  @override
  Widget build(BuildContext context) {
    final none = Icon(app.id == editorId ? Icons.edit_note : Icons.apps, size: size, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return app.icon == null
        ? none
        : Image.memory(app.icon!, width: size, height: size, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, _, _) => none);
  }
}

/// Finds the program that opens [entry]. The menu shows at once and the name
/// follows, because the system can take a moment to answer.
class UsualApp extends StatefulWidget {
  const UsualApp({super.key, required this.entry, required this.builder, this.remote = false});
  final Entry entry;
  final bool remote;
  final Widget Function(AppInfo? app) builder;
  @override
  State<UsualApp> createState() => _UsualAppState();
}

class _UsualAppState extends State<UsualApp> {
  /// The last answers, by file type and chosen program.
  static final _known = <String, AppInfo?>{};
  late final String _own = app.openers[widget.entry.ext] ?? '';
  late final String _key = '${widget.entry.ext}|$_own';
  late AppInfo? _app = app.editorFirst(widget.entry) ? _editor : _known[_key];
  static const _editor = AppInfo(editorId, editorName);

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    // A file on a server can only be judged by its name.
    if (app.editorFirst(widget.entry) && (widget.remote || await looksLikeText(widget.entry.path)) && await Handoff.hasEditor()) return;
    var a = await Native.appFor(widget.entry.path, _own);
    // Removed since it was chosen.
    if (a == null && _own.isNotEmpty) a = await Native.appFor(widget.entry.path);
    // Without an extension the answer is for this one file only.
    if (widget.entry.ext.isNotEmpty) _known[_key] = a;
    if (mounted) setState(() => _app = a);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_app);
}

/// Lets the person pick a program for [e], this once or for its file type.
Future<void> chooseApp(BuildContext context, Pane pane, Entry e) async {
  final r = await showDialog<(String, bool)>(context: context, builder: (_) => AppChooser(entry: e));
  if (r == null) return;
  final (id, always) = r;
  // The system's choice needs no note, unless IngUn Text Editor would step in.
  if (always) app.change(() => id.isEmpty && !(app.editor && editorOpens(e)) ? app.openers.remove(e.ext) : app.openers[e.ext] = id);
  if (context.mounted) await openEntry(context, pane, e, using: id);
}

class AppChooser extends StatefulWidget {
  const AppChooser({super.key, required this.entry});
  final Entry entry;
  @override
  State<AppChooser> createState() => _AppChooserState();
}

class _AppChooserState extends State<AppChooser> {
  List<AppInfo>? _apps;
  late String _picked = app.openers[widget.entry.ext] ?? '';
  bool _all = false;

  Entry get _e => widget.entry;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final list = await Native.appsFor(_e.path, all: _all);
    // One that was picked by hand is not in the system's list.
    if (_picked.isNotEmpty && !list.any((a) => a.id == _picked)) {
      final own = await Native.appFor(_e.path, _picked);
      if (own != null) list.insert(0, own);
    }
    if (!mounted) return;
    setState(() {
      _apps = list;
      if (!list.any((a) => a.id == _picked)) _picked = list.firstOrNull?.id ?? '';
    });
  }

  Future<void> _browse() async {
    final a = await Native.pickApp();
    if (a == null || !mounted) return;
    setState(() {
      if (!_apps!.any((x) => x.id == a.id)) _apps!.insert(0, a);
      _picked = a.id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final apps = _apps;
    final ready = apps != null && apps.isNotEmpty;
    return AlertDialog(
      title: Text(to('title', [_e.name]), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (apps == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)))
          else if (apps.isEmpty)
            Padding(padding: const EdgeInsets.all(12), child: Text(to('none'), style: TextStyle(color: cs.onSurfaceVariant)))
          else
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView(shrinkWrap: true, children: [
                  for (final a in apps)
                    ListTile(
                      dense: !touchUi,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      leading: AppIcon(app: a, size: 28),
                      title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: a.id.isEmpty ? Text(to('system')) : null,
                      selected: a.id == _picked,
                      selectedTileColor: cs.primary.withValues(alpha: 0.12),
                      trailing: a.id == _picked ? const Icon(Icons.check, size: 20) : null,
                      onTap: () => setState(() => _picked = a.id),
                    ),
                ]),
              ),
            ),
          if (apps != null && !_all)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Platform.isAndroid
                  ? TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _all = true;
                          _apps = null;
                        });
                        unawaited(_load());
                      },
                      icon: const Icon(Icons.apps, size: 18),
                      label: Text(to('all')))
                  : TextButton.icon(onPressed: _browse, icon: const Icon(Icons.folder_open, size: 18), label: Text(to('browse'))),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        OutlinedButton(onPressed: ready ? () => Navigator.pop(context, (_picked, false)) : null, child: Text(to('once'))),
        // A type can only be remembered by its extension.
        if (_e.ext.isNotEmpty)
          FilledButton(onPressed: ready ? () => Navigator.pop(context, (_picked, true)) : null, child: Text(to('always', [_e.ext]))),
      ],
    );
  }
}
