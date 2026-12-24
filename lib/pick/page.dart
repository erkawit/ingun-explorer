import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/native.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import '../ui/delete.dart';
import '../ui/dialogs.dart';
import '../ui/eject.dart';
import '../ui/frame.dart';
import '../ui/pane.dart';
import '../ui/preview.dart';
import 'request.dart';
import 'text.dart';

/// The window in which another program chooses or saves files.
Future<void> runPick() async {
  final request = PickRequest.parse(await Native.pickRequest());
  await AppState.load();
  app.guest = true;
  app.workspaces
    ..clear()
    ..add(Workspace('', [app.freshTab()]));
  app.workspace = 0;
  runApp(AppFrame(home: PickPage(request: request)));
}

class PickPage extends StatefulWidget {
  const PickPage({super.key, required this.request});
  final PickRequest request;
  @override
  State<PickPage> createState() => _PickPageState();
}

class _PickPageState extends State<PickPage> {
  PickRequest get _request => widget.request;
  final Pane _pane = app.pane;
  final _name = TextEditingController(), _find = TextEditingController();
  final _nameFocus = FocusNode(), _listFocus = FocusNode(), _findFocus = FocusNode();
  final _subs = <StreamSubscription<dynamic>>[];
  String _told = '';

  /// The name in the box came from the list, not from the keyboard.
  bool _fromList = false;
  bool _busy = false;

  bool get _folders => _request.mode == PickMode.folder;

  @override
  void initState() {
    super.initState();
    _pane
      ..picking = Picking(_request, (e) => _finish(e.name))
      ..addListener(_changed);
    _name.text = _request.name;
    _selectStem();
    _subs.add(app.messages.stream.listen(_say));
    _subs.add(Native.volumesChanged.listen((_) => unawaited(app.volumesChanged())));
    _subs.add(Native.pickAnswers.stream.listen(_answered));
    unawaited(Native.windowTitle(_request.title.isNotEmpty
        ? _request.title
        : switch (_request.mode) { PickMode.open => tr('open'), PickMode.save => tk('saveAs'), PickMode.folder => tk('chooseFolder') }));
    unawaited(_start());
  }

  @override
  void dispose() {
    _pane
      ..removeListener(_changed)
      ..picking = null;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    for (final c in <ChangeNotifier>[_name, _find, _nameFocus, _listFocus, _findFocus]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _start() async {
    // The folder of last time may be on a drive or server that is gone.
    Future<bool> there(String d) => FileSystemEntity.isDirectory(d).timeout(const Duration(seconds: 3), onTimeout: () => false);
    for (final d in [_request.folder, app.places[_request.mode == PickMode.open ? 'downloads' : 'documents'] ?? '', app.places['home'] ?? '']) {
      if (d.isNotEmpty && await there(d)) return _pane.go(null, p.normalize(d), history: false);
    }
    await _pane.go(null, '', history: false);
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis), duration: const Duration(seconds: 4)));
  }

  /// The name without its ending, which seldom changes.
  void _selectStem() {
    final dot = _request.mode == PickMode.save ? _name.text.lastIndexOf('.') : -1;
    _name.selection = TextSelection(baseOffset: 0, extentOffset: dot > 0 ? dot : _name.text.length);
  }

  void _changed() {
    if (_pane.path != _told) {
      _told = _pane.path;
      _find.clear();
      unawaited(Native.pickSend('folder\t$_told\n'));
    }
    final names = [for (final e in _pane.selection) if (e.isDir == _folders) e.name];
    if (names.isNotEmpty) {
      _name.text = PickRequest.join(names);
      _fromList = true;
    } else if (_fromList && _request.mode != PickMode.save) {
      _name.clear();
      _fromList = false;
    }
    setState(() {});
  }

  void _typed(String _) {
    _fromList = false;
    _pane.clearSelection();
    setState(() {});
  }

  /// The single folder that the button leads into, instead of choosing.
  Entry? get _into {
    if (_folders) return null;
    final s = _pane.selection;
    return s.length == 1 && s.first.isDir ? s.first : null;
  }

  void _setType(int i) {
    final before = _request.filter;
    _request
      ..type = i
      ..typed = null;
    if (before != null) _name.text = _request.retyped(_name.text, before);
    unawaited(Native.pickSend('type\t${i + 1}\n'));
    _pane.clearSelection();
    _pane.reapply();
  }

  Future<void> _press() async {
    final into = _into;
    if (into != null) return _pane.go(null, into.path);
    await _finish(_name.text);
  }

  Future<void> _finish(String text) async {
    if (_busy) return;
    setState(() => _busy = true);
    var sent = false;
    try {
      final step = await pickStep(_request, _pane.path, text, Native.fileTypeKnown);
      if (!mounted) return;
      switch (step) {
        case null:
          _nameFocus.requestFocus();
        case PickGo(:final folder):
          _name.clear();
          await _pane.go(null, folder);
        case PickOnly(:final pattern):
          _request.typed = PickFilter('', pattern);
          _pane.reapply();
        case PickProblem(:final what, :final name):
          _say(tk(what.name, [name]));
          _nameFocus.requestFocus();
        case PickDone(:final paths, :final replaces, :final creates):
          final name = p.basename(paths.first);
          if (replaces && !await _ask(tk('replaceAsk', [name]), tr('replace'))) return;
          if (creates && !await _ask(tk('createAsk', [name]), tk('create'))) return;
          sent = true;
          await Native.pickSend('${[for (final x in paths) 'file\t$x\n'].join()}ok\n');
      }
    } on FileSystemException catch (e) {
      _say(describeError(e));
    } finally {
      // Otherwise the other program has the word now, see [_answered].
      if (mounted && !sent) setState(() => _busy = false);
    }
  }

  /// The other program did not take what was chosen, or it leads elsewhere.
  void _answered(String line) {
    final part = line.split('\t');
    if (part.first == 'control') return setState(() => _request.put(PickControl.parse(part)));
    setState(() => _busy = false);
    _nameFocus.requestFocus();
    if (part.first == 'go' && part.length > 1) unawaited(_pane.go(null, part[1]));
  }

  Future<bool> _ask(String question, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(question)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
            FilledButton(autofocus: true, onPressed: () => Navigator.pop(c, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _cancel() async {
    await Native.pickSend('cancel\n');
    await Native.pickClose();
  }

  Future<void> _windows() async {
    await Native.pickSend('windows\n');
    await Native.pickClose();
  }

  // ---- keyboard

  bool get _typing => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final f = _command(e.logicalKey);
    f?.call();
    return f == null ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  VoidCallback? _command(LogicalKeyboardKey key) {
    final k = HardwareKeyboard.instance;
    final shift = k.isShiftPressed;
    // These work from the text boxes too.
    final f = switch (key) {
      LogicalKeyboardKey.escape => () => unawaited(_cancel()),
      LogicalKeyboardKey.f5 => _pane.refresh,
      LogicalKeyboardKey.arrowUp when k.isAltPressed => _pane.up,
      LogicalKeyboardKey.arrowLeft when k.isAltPressed => _pane.back,
      LogicalKeyboardKey.arrowRight when k.isAltPressed => _pane.forward,
      LogicalKeyboardKey.keyD when k.isAltPressed => _editPath,
      LogicalKeyboardKey.keyL when k.isControlPressed => _editPath,
      LogicalKeyboardKey.keyF when k.isControlPressed => _findFocus.requestFocus,
      LogicalKeyboardKey.keyN when k.isControlPressed && shift => () => unawaited(newFolderIn(context, _pane)),
      _ => null,
    };
    if (f != null || _typing || k.isAltPressed) return f;
    if (k.isControlPressed) return key == LogicalKeyboardKey.keyA && _request.many ? _pane.selectAll : null;
    final cols = app.grid ? gridColumns(_pane) : 1;
    void step(int d) {
      if (_pane.entries.isEmpty) return;
      selectRow(context, _pane, (_pane.cursor < 0 ? 0 : _pane.cursor + d).clamp(0, _pane.entries.length - 1), range: shift && _request.many);
    }

    return switch (key) {
      LogicalKeyboardKey.arrowDown => () => step(cols),
      LogicalKeyboardKey.arrowUp => () => step(-cols),
      LogicalKeyboardKey.arrowRight when app.grid => () => step(1),
      LogicalKeyboardKey.arrowLeft when app.grid => () => step(-1),
      LogicalKeyboardKey.pageDown => () => step(15 * cols),
      LogicalKeyboardKey.pageUp => () => step(-15 * cols),
      LogicalKeyboardKey.home => () => step(-_pane.entries.length),
      LogicalKeyboardKey.end => () => step(_pane.entries.length),
      LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter => () {
          final s = _pane.selection;
          s.length == 1 && s.first.isDir ? _pane.go(null, s.first.path) : unawaited(_press());
        },
      LogicalKeyboardKey.backspace => _pane.up,
      LogicalKeyboardKey.space => () => quickLook(context, _pane),
      LogicalKeyboardKey.f2 => () => renameSelection(context, _pane),
      LogicalKeyboardKey.delete => () => confirmDelete(context, _pane, forever: shift),
      _ => null,
    };
  }

  void _editPath() {
    PathBarState.editRequest = _pane;
    _pane.reapply();
  }

  // ---- layout

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Focus(
        onKeyEvent: _key,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(children: [
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(width: 196, child: _places(cs)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(children: [
                    _tools(cs),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Focus(
                        focusNode: _listFocus,
                        child: Listener(onPointerDown: (_) => _listFocus.requestFocus(), child: PaneView(pane: _pane, side: 0)),
                      ),
                    ),
                  ]),
                ),
                if (app.preview) ...[
                  const SizedBox(width: 10),
                  Container(
                    width: 260,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: cs.outlineVariant)),
                    child: PreviewPane(pane: _pane),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: 10),
            _bottom(cs),
          ]),
        ),
      ),
    );
  }

  Widget _tools(ColorScheme cs) {
    Widget tool(IconData i, String tip, VoidCallback? f, {bool on = false}) => IconButton(
        tooltip: tip, visualDensity: VisualDensity.compact, iconSize: 20, color: on ? cs.primary : null, onPressed: f, icon: Icon(i));
    return Row(children: [
      TextButton.icon(
          onPressed: _pane.isHome ? null : () => newFolderIn(context, _pane),
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: Text(tr('newFolder'))),
      const Spacer(),
      SizedBox(
        width: 230,
        child: TextField(
          controller: _find,
          focusNode: _findFocus,
          enabled: !_pane.isHome,
          onChanged: _pane.setFilter,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
              hintText: tr('filter'),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              prefixIcon: const Icon(Icons.search, size: 18),
              prefixIconConstraints: const BoxConstraints(minWidth: 34)),
        ),
      ),
      const SizedBox(width: 6),
      tool(app.grid ? Icons.view_list_outlined : Icons.grid_view, tr('gridView'), () => app.setView(() => app.grid = !app.grid)),
      tool(Icons.view_sidebar_outlined, tr('previewPane'), () => app.change(() => app.preview = !app.preview), on: app.preview),
    ]);
  }

  Widget _places(ColorScheme cs) {
    Widget row(IconData i, String label, String path) {
      final on = _pane.path == path;
      return Material(
        color: on ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: () => _pane.go(null, path),
          child: Container(
            constraints: const BoxConstraints(minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(children: [
              Icon(i, size: 18, color: on ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w600 : null))),
            ]),
          ),
        ),
      );
    }

    final pins = [for (final x in app.pins) if (x.conn == null) x.path];
    return ListView(children: [
      row(Icons.computer, tr('thisDevice'), ''),
      for (final e in app.places.entries) row(placeIcon(e.key), tr(e.key), e.value),
      if (pins.isNotEmpty || _request.places.isNotEmpty) const Divider(height: 13),
      for (final x in {..._request.places, ...pins}) row(Icons.folder_outlined, app.folderName(null, x), x),
      const Divider(height: 13),
      for (final v in app.volumes) row(volumeIcon(v), v.label, v.path),
    ]);
  }

  /// What the other program adds, which only it knows how to use.
  Widget _control(PickControl c, ColorScheme cs) {
    void tell(String kind, [String value = '']) => unawaited(Native.pickSend('$kind\t${c.id}\t$value\n'));
    const small = TextStyle(fontSize: 13);
    return switch (c.kind) {
      'button' => OutlinedButton(onPressed: c.enabled ? () => tell('button') : null, child: Text(c.label)),
      'check' => Row(mainAxisSize: MainAxisSize.min, children: [
          Checkbox(
              visualDensity: VisualDensity.compact,
              value: c.checked,
              onChanged: c.enabled
                  ? (v) {
                      setState(() => c.checked = v!);
                      tell('check', v! ? '1' : '0');
                    }
                  : null),
          Text(c.label, style: small),
        ]),
      'list' => DropdownButton<String>(
          isDense: true,
          value: c.items.any((i) => i.$1 == c.selected) ? c.selected : null,
          style: small.copyWith(color: cs.onSurface, fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily),
          items: [for (final (id, label) in c.items) DropdownMenuItem(value: id, child: Text(label))],
          onChanged: c.enabled
              ? (v) {
                  setState(() => c.selected = v!);
                  tell('item', v!);
                }
              : null),
      'edit' => SizedBox(
          width: 180,
          child: TextFormField(
              key: ValueKey((c.id, identityHashCode(c))),
              initialValue: c.text,
              enabled: c.enabled,
              style: small,
              onChanged: (v) {
                c.text = v;
                tell('edit', v);
              }),
        ),
      'text' => Text(c.label, style: small.copyWith(color: cs.onSurfaceVariant)),
      _ => const SizedBox(),
    };
  }

  Widget _bottom(ColorScheme cs) {
    final into = _into;
    final ready = !_busy && (into != null || _name.text.trim().isNotEmpty || (_folders && !_pane.isHome));
    final label = into != null
        ? tr('open')
        : _request.ok.isNotEmpty
            ? _request.ok
            : switch (_request.mode) { PickMode.open => tr('open'), PickMode.save => tr('save'), PickMode.folder => tk('select') };
    return Column(children: [
      Row(children: [
        Text(_request.label.isNotEmpty ? _request.label : tk(_folders ? 'folder' : 'fileName'), style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: _name,
            focusNode: _nameFocus,
            autofocus: true,
            onChanged: _typed,
            // Keeps the cursor there, which submitting would take away.
            onEditingComplete: () => unawaited(_press()),
            style: const TextStyle(fontSize: 13.5),
            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
          ),
        ),
        if (!_folders && _request.filters.isNotEmpty) ...[
          const SizedBox(width: 10),
          SizedBox(
            width: 250,
            child: DropdownButtonFormField<int>(
              initialValue: _request.type,
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
              style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily),
              items: [
                for (final (i, f) in _request.filters.indexed)
                  DropdownMenuItem(value: i, child: Text(f.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (i) => _setType(i!),
            ),
          ),
        ],
      ]),
      if (_request.controls.any((c) => c.visible))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final c in _request.controls)
              if (c.visible) _control(c, cs),
          ]),
        ),
      const SizedBox(height: 10),
      Row(children: [
        TextButton(onPressed: _busy ? null : _windows, child: Text(tk('windows'), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant))),
        const Spacer(),
        FilledButton(onPressed: ready ? _press : null, child: Text(label)),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: _cancel, child: Text(_request.cancel.isNotEmpty ? _request.cancel : tr('cancel'))),
      ]),
    ]);
  }
}
