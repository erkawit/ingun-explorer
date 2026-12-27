import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide showSearch;

import '../core/native.dart';
import '../core/natural.dart';
import '../core/transfer.dart';
import '../i18n.dart';
import '../state.dart';
import 'burn.dart';
import 'delete.dart';
import 'dialogs.dart';
import 'editor.dart';
import 'lan_scan.dart';
import 'lan_text.dart';
import 'nearby.dart';
import 'drag.dart';
import 'pane.dart';
import 'preview.dart';
import 'share.dart';
import 'search.dart';
import 'sheets.dart';
import 'sidebar.dart';
import 'keys.dart';
import 'update.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _focus = FocusNode();
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _access = true;
  double _split = 0.5;
  String _typed = '';
  DateTime _typedAt = DateTime.now();
  Timer? _drives;
  final _subs = <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subs.add(app.messages.stream.listen((m) {
      if (!mounted) return;
      final wide = MediaQuery.sizeOf(context).width > 480;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(m, maxLines: 3, overflow: TextOverflow.ellipsis), width: wide ? 420 : null, duration: const Duration(seconds: 4)));
    }));
    _subs.add(Native.openRequests.stream.listen(app.openPath));
    // One drive can report several times, once for each of its parts.
    _subs.add(Native.volumesChanged.listen((_) {
      _drives?.cancel();
      _drives = Timer(const Duration(milliseconds: 600), () => unawaited(app.volumesChanged()));
    }));
    unawaited(_checkAccess());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed) return;
    unawaited(_checkAccess());
    // Back from the settings, where drives are ejected.
    if (Platform.isAndroid && _access) unawaited(app.volumesChanged());
  }

  Future<void> _checkAccess() async {
    final ok = await Native.hasStorageAccess();
    if (ok && !_access) {
      await app.loadPlaces();
      app.refreshVisible();
    }
    if (ok) app.startServices();
    if (mounted && ok != _access) setState(() => _access = ok);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _drives?.cancel();
    _focus.dispose();
    super.dispose();
  }

  // ---- keyboard

  bool get _typing => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || _typing) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    final ctrl = commandDown, shift = k.isShiftPressed, alt = k.isAltPressed;
    final pane = app.pane, key = e.logicalKey;
    final f = _command(key, ctrl, shift, alt, pane);
    if (f != null) {
      f();
      return KeyEventResult.handled;
    }
    // Typing letters jumps to the first matching name.
    final c = e.character;
    if (!ctrl && !alt && c != null && c.trim().isNotEmpty && c.codeUnitAt(0) > 32) {
      final now = DateTime.now();
      _typed = now.difference(_typedAt).inMilliseconds > 900 ? c : _typed + c;
      _typedAt = now;
      final i = pane.entries.indexWhere((x) => x.name.toLowerCase().startsWith(_typed.toLowerCase()));
      if (i >= 0) selectRow(context, pane, i);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  VoidCallback? _command(LogicalKeyboardKey key, bool ctrl, bool shift, bool alt, Pane pane) {
    // Command+Tab, Command+H and Command+Up mean something else on a Mac.
    if (Platform.isMacOS) {
      if (key == LogicalKeyboardKey.tab && HardwareKeyboard.instance.isControlPressed) {
        return () => app.showTab((app.ws.active + (shift ? -1 : 1)) % app.ws.tabs.length);
      }
      if (HardwareKeyboard.instance.isControlPressed) return null;
      if (ctrl) {
        final f = switch (key) {
          LogicalKeyboardKey.arrowUp => pane.up,
          LogicalKeyboardKey.arrowDown => () {
              if (pane.selection.length == 1) openEntry(context, pane, pane.selection.first);
            },
          LogicalKeyboardKey.bracketLeft => pane.back,
          LogicalKeyboardKey.bracketRight => pane.forward,
          LogicalKeyboardKey.backspace => () => confirmDelete(context, pane, forever: alt),
          LogicalKeyboardKey.period when shift => () => app.setView(() => app.showHidden = !app.showHidden),
          LogicalKeyboardKey.comma => () => showSettings(context),
          _ => null,
        };
        if (f != null) return f;
        if (key == LogicalKeyboardKey.keyH || key == LogicalKeyboardKey.keyM || key == LogicalKeyboardKey.keyQ) return null;
      }
    }
    if (ctrl) {
      return switch (key) {
        LogicalKeyboardKey.keyC => () => app.setClip(pane, false),
        LogicalKeyboardKey.keyX => () => app.setClip(pane, true),
        LogicalKeyboardKey.keyV => () => pasteInto(context, pane),
        LogicalKeyboardKey.keyA => pane.selectAll,
        LogicalKeyboardKey.keyZ => shift ? app.redo : app.undo,
        LogicalKeyboardKey.keyY => app.redo,
        LogicalKeyboardKey.keyT => app.openTab,
        LogicalKeyboardKey.keyW => () => app.closeTab(app.ws.active),
        LogicalKeyboardKey.tab => () => app.showTab((app.ws.active + (shift ? -1 : 1)) % app.ws.tabs.length),
        LogicalKeyboardKey.keyF || LogicalKeyboardKey.keyP => () => showSearch(context),
        LogicalKeyboardKey.keyR => pane.refresh,
        LogicalKeyboardKey.keyD => app.toggleDual,
        LogicalKeyboardKey.keyL => () {
            PathBarState.editRequest = pane;
            pane.reapply();
          },
        LogicalKeyboardKey.keyH => () => app.setView(() => app.showHidden = !app.showHidden),
        LogicalKeyboardKey.keyN when shift => () => newFolderIn(context, pane),
        LogicalKeyboardKey.keyN => Native.secondWindow,
        LogicalKeyboardKey.equal || LogicalKeyboardKey.numpadAdd => () => app.change(() => app.textScale = (app.textScale + 0.1).clamp(0.8, 1.6)),
        LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract => () => app.change(() => app.textScale = (app.textScale - 0.1).clamp(0.8, 1.6)),
        LogicalKeyboardKey.digit0 => () => app.change(() => app.textScale = 1),
        _ => null,
      };
    }
    if (alt) {
      return switch (key) {
        LogicalKeyboardKey.arrowLeft => pane.back,
        LogicalKeyboardKey.arrowRight => pane.forward,
        LogicalKeyboardKey.arrowUp => pane.up,
        LogicalKeyboardKey.keyP => () => app.change(() => app.preview = !app.preview),
        _ => null,
      };
    }
    final cols = app.grid ? gridColumns(pane) : 1;
    void step(int d) {
      if (pane.entries.isEmpty) return;
      selectRow(context, pane, (pane.cursor < 0 ? 0 : pane.cursor + d).clamp(0, pane.entries.length - 1), range: shift);
    }

    return switch (key) {
      LogicalKeyboardKey.arrowDown => () => step(cols),
      LogicalKeyboardKey.arrowUp => () => step(-cols),
      LogicalKeyboardKey.arrowRight when app.grid => () => step(1),
      LogicalKeyboardKey.arrowLeft when app.grid => () => step(-1),
      LogicalKeyboardKey.pageDown => () => step(15 * cols),
      LogicalKeyboardKey.pageUp => () => step(-15 * cols),
      LogicalKeyboardKey.home => () => step(-pane.entries.length),
      LogicalKeyboardKey.end => () => step(pane.entries.length),
      LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter => () {
          final s = pane.selection;
          if (s.length == 1) openEntry(context, pane, s.first);
        },
      LogicalKeyboardKey.backspace => pane.up,
      LogicalKeyboardKey.space => () => quickLook(context, pane),
      LogicalKeyboardKey.delete => () => confirmDelete(context, pane, forever: shift),
      LogicalKeyboardKey.escape => pane.clearSelection,
      LogicalKeyboardKey.f2 => () => renameSelection(context, pane),
      LogicalKeyboardKey.f5 => app.tab.dual && pane.selection.isNotEmpty ? () => sendToOther(context, move: false) : pane.refresh,
      LogicalKeyboardKey.f6 => () => sendToOther(context, move: true),
      LogicalKeyboardKey.tab when app.tab.dual => () => app.activate(1 - app.tab.active),
      _ => null,
    };
  }

  // ---- layout

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final size = MediaQuery.sizeOf(context);
          final wide = size.width >= 700;
          final body = !_access ? const StorageGate() : (wide ? _wide(context, size) : _narrow(context));
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (did, _) {
              if (did) return;
              final x = app.pane;
              if (_scaffold.currentState?.isDrawerOpen ?? false) {
                _scaffold.currentState!.closeDrawer();
              } else if (x.selected.isNotEmpty) {
                x.clearSelection();
              } else if (x.canBack) {
                x.back();
              } else if (!x.isHome) {
                x.go(null, '', history: false);
              } else {
                SystemNavigator.pop();
              }
            },
            child: Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _key,
              child: NativeDrops(
                child: Scaffold(
                  key: _scaffold,
                  drawer: wide ? null : Drawer(width: 300, child: SafeArea(child: Sidebar(onPick: () => _scaffold.currentState?.closeDrawer()))),
                  body: SafeArea(child: body),
                ),
              ),
            ),
          );
        },
      );

  Widget _tool(IconData i, String tip, VoidCallback? f, {bool on = false, bool tight = false}) => IconButton(
        tooltip: tip,
        // Nine have to fit next to each other on a narrow phone.
        constraints: tight ? const BoxConstraints(minWidth: 36, minHeight: 44) : null,
        style: tight ? IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap, padding: EdgeInsets.zero) : null,
        iconSize: 20,
        isSelected: on,
        color: on ? Theme.of(context).colorScheme.primary : null,
        onPressed: f,
        icon: Icon(i),
      );

  /// Two ways to delete, or straight to the only one where there is no bin.
  Widget _deleteTool(Pane x) => !canTrash(x)
      ? _tool(Icons.delete_forever_outlined, tr('deleteForever'), () => confirmDelete(context, x, forever: true), tight: true)
      : MenuAnchor(
          menuChildren: [
            MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline), onPressed: () => confirmDelete(context, x), child: Text(toTrashLabel)),
            MenuItemButton(
                leadingIcon: Icon(Icons.delete_forever_outlined, color: Theme.of(context).colorScheme.error),
                onPressed: () => confirmDelete(context, x, forever: true),
                child: Text('${tr('deleteForever')}…')),
          ],
          builder: (_, menu, _) => _tool(Icons.delete_outline, tr('delete'), () => menu.isOpen ? menu.close() : menu.open(), tight: true),
        );

  Widget _panes(bool sideBySide) {
    final t = app.tab;
    if (!t.dual) return PaneView(key: ObjectKey(t.left), pane: t.left, side: 0);
    return LayoutBuilder(builder: (context, box) {
      final total = sideBySide ? box.maxWidth : box.maxHeight;
      final first = (total - 8) * _split;
      return Flex(direction: sideBySide ? Axis.horizontal : Axis.vertical, children: [
        SizedBox(width: sideBySide ? first : null, height: sideBySide ? null : first, child: PaneView(key: ObjectKey(t.left), pane: t.left, side: 0)),
        _divider(sideBySide, (d) => setState(() => _split = (_split + d / total).clamp(0.2, 0.8)), () => setState(() => _split = 0.5)),
        Expanded(child: PaneView(key: ObjectKey(t.right), pane: t.right, side: 1)),
      ]);
    });
  }

  /// The gap between two areas: drag it to resize, double-click to reset.
  Widget _divider(bool sideBySide, void Function(double) move, VoidCallback reset) => _Divider(sideBySide: sideBySide, move: move, reset: reset);

  /// Leaves the file list room for its names.
  double _previewWidth(Size size) => (size.width * app.previewPart).clamp(200, max(200, size.width - (app.sidebar ? 640 : 400)));

  Widget _wide(BuildContext context, Size size) {
    final cs = Theme.of(context).colorScheme;
    final x = app.pane;
    final roomy = size.width >= 1000;
    return Row(children: [
      // Not const, or new tabs and connections would only show up at the next resize.
      // ignore: prefer_const_constructors
      if (app.sidebar) SizedBox(width: (228 * app.textScale).clamp(200, 320), child: Sidebar()),
      Expanded(
        child: Padding(
          padding: EdgeInsets.fromLTRB(app.sidebar ? 0 : 8, 0, 8, 8),
          child: Column(children: [
            SizedBox(
              height: 48,
              child: Row(children: [
                _tool(Icons.menu_open, tr('tabs'), () => app.change(() => app.sidebar = !app.sidebar)),
                _tool(Icons.create_new_folder_outlined, tr('newFolder'), x.isHome ? null : () => newFolderIn(context, x)),
                if (app.editor)
                  Builder(
                      builder: (c) => _tool(
                          Icons.note_add_outlined,
                          tx('create'),
                          !canCreateFile(x)
                              ? null
                              : () {
                                  final b = c.findRenderObject()! as RenderBox;
                                  unawaited(showNewFileMenu(context, x, b.localToGlobal(Offset(0, b.size.height))));
                                })),
                _tool(Icons.undo, app.nextUndo == null ? tr('undo') : '${tr('undo')}: ${app.nextUndo!.label}', app.nextUndo == null ? null : app.undo),
                _tool(Icons.redo, app.nextRedo == null ? tr('redo') : '${tr('redo')}: ${app.nextRedo!.label}', app.nextRedo == null ? null : app.redo),
                const SizedBox(width: 8),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Material(
                        color: cs.surface,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: cs.outlineVariant)),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => showSearch(context),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            child: Row(children: [
                              Icon(Icons.search, size: 18, color: cs.onSurfaceVariant),
                              const SizedBox(width: 8),
                              Expanded(child: Text(tr('search'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13.5))),
                              if (roomy) Text(keysText('Ctrl+F'), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _tool(Icons.vertical_split_outlined, '${tr('dualPane')} (${keysText('Ctrl+D')})', app.toggleDual, on: app.tab.dual),
                _tool(app.grid ? Icons.view_list_outlined : Icons.grid_view, tr('gridView'), () => app.setView(() => app.grid = !app.grid)),
                _tool(Icons.view_sidebar_outlined, '${tr('previewPane')} (${keysText('Alt+P')})', () => app.change(() => app.preview = !app.preview), on: app.preview),
                const UpdateButton(),
                _transferButton(),
                _menu(),
              ]),
            ),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _panes(size.width >= size.height || size.width > 900)),
                if (app.preview && size.width > 860) ...[
                  _divider(true, (d) => app.change(() => app.previewPart = (_previewWidth(size) - d) / size.width), () => app.change(() => app.previewPart = 0.24)),
                  Container(
                    width: _previewWidth(size),
                    decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: cs.outlineVariant)),
                    clipBehavior: Clip.antiAlias,
                    child: PreviewPane(pane: app.pane),
                  ),
                ],
              ]),
            ),
            if (touchUi) _selectionBar(),
            // ignore: prefer_const_constructors
            BurnBar(),
            _progress(),
          ]),
        ),
      ),
    ]);
  }

  Widget _narrow(BuildContext context) => Column(children: [
        SizedBox(
          height: 52,
          child: Row(children: [
            _tool(Icons.menu, tr('tabs'), () => _scaffold.currentState?.openDrawer()),
            Expanded(
              child: ListenableBuilder(
                  listenable: app.pane,
                  builder: (_, _) => Text(app.pane.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
            ),
            _tool(Icons.search, tr('search'), () => showSearch(context)),
            _tool(Icons.splitscreen_outlined, tr('dualPane'), app.toggleDual, on: app.tab.dual),
            const UpdateButton(),
            _transferButton(),
            _menu(),
          ]),
        ),
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 6), child: _drawerEdge(_panes(false)))),
        _selectionBar(),
        // ignore: prefer_const_constructors
        BurnBar(),
        _progress(),
      ]);

  /// Opens the sidebar when a folder is dragged to the left edge, so that it
  /// can be pinned there.
  Widget _drawerEdge(Widget child) => Stack(children: [
        Positioned.fill(child: child),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 36,
          child: DragTarget<DragFiles>(
            onWillAcceptWithDetails: (d) {
              if (pinnable(d.data)) _scaffold.currentState?.openDrawer();
              // Only a doorway: the drop itself belongs to what lies below.
              return false;
            },
            builder: (_, _, _) => const SizedBox.expand(),
          ),
        ),
      ]);

  /// Actions for the selected files, within reach of the thumb.
  Widget _selectionBar() => ListenableBuilder(
        listenable: Listenable.merge([app.tab.left, app.tab.right]),
        builder: (context, _) {
          final x = app.pane;
          final cs = Theme.of(context).colorScheme;
          final n = x.selected.length;
          final clip = app.clip != null && !x.isHome;
          if (n == 0 && !clip) return const SizedBox();
          return Container(
            color: cs.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              if (n == 0) ...[
                TextButton.icon(onPressed: () => pasteInto(context, x), icon: const Icon(Icons.paste), label: Text('${tr('paste')} (${app.clip!.entries.length})')),
                TextButton(onPressed: () => app.change(() => app.clip = null), child: Text(tr('cancel'))),
              ] else ...[
                _tool(Icons.close, tr('cancel'), x.clearSelection, tight: true),
                Text('$n', style: const TextStyle(fontWeight: FontWeight.w600)),
                _tool(Icons.copy, tr('copy'), () {
                  app.setClip(x, false);
                  x.clearSelection();
                }, tight: true),
                _tool(Icons.cut, tr('cut'), () {
                  app.setClip(x, true);
                  x.clearSelection();
                }, tight: true),
                _tool(Icons.share_outlined, tr('share'), () => showShareSheet(context, x), tight: true),
                _tool(Icons.drive_file_rename_outline, tr('rename'), () => renameSelection(context, x), tight: true),
                _tool(Icons.visibility_outlined, tr('quickLook'), () => quickLook(context, x), tight: true),
                _tool(Icons.select_all, tr('selectAll'), x.selectAll, tight: true),
                _deleteTool(x),
              ],
            ]),
          );
        },
      );

  Widget _transferButton() {
    final n = app.activeJobs;
    return Badge(
      isLabelVisible: n > 0,
      label: Text('$n'),
      offset: const Offset(-4, 4),
      child: _tool(Icons.swap_vert, tr('transfers'), () => showTransfers(context)),
    );
  }

  Widget _menu() => PopupMenuButton<VoidCallback>(
        tooltip: tr('more'),
        icon: const Icon(Icons.more_vert, size: 20),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          if (MediaQuery.sizeOf(context).width < 700) ...[
            PopupMenuItem(value: () => newFolderIn(context, app.pane), enabled: !app.pane.isHome, child: Text(tr('newFolder'))),
            if (app.editor)
              PopupMenuItem(
                  value: () => showNewFileMenu(context, app.pane, Offset(MediaQuery.sizeOf(context).width, 48)),
                  enabled: canCreateFile(app.pane),
                  child: Text(tx('create'))),
            PopupMenuItem(value: app.undo, enabled: app.nextUndo != null, child: Text('${tr('undo')}${app.nextUndo == null ? '' : ': ${app.nextUndo!.label}'}')),
            PopupMenuItem(value: app.redo, enabled: app.nextRedo != null, child: Text('${tr('redo')}${app.nextRedo == null ? '' : ': ${app.nextRedo!.label}'}')),
            CheckedPopupMenuItem(value: () => app.setView(() => app.grid = !app.grid), checked: app.grid, child: Text(tr('gridView'))),
            const PopupMenuDivider(),
          ],
          for (final (k, l) in [(SortKey.name, 'name'), (SortKey.size, 'size'), (SortKey.modified, 'modified'), (SortKey.type, 'type')])
            CheckedPopupMenuItem(
                value: () => app.setView(() {
                      app.sortDesc = app.sort == k && !app.sortDesc;
                      app.sort = k;
                    }),
                checked: app.sort == k,
                child: Text('${tr('sortBy')}: ${tr(l)}')),
          CheckedPopupMenuItem(value: () => app.setView(() => app.showHidden = !app.showHidden), checked: app.showHidden, child: Text(tr('hiddenFiles'))),
          const PopupMenuDivider(),
          PopupMenuItem(value: Native.secondWindow, child: Text(tr('secondWindow'))),
          PopupMenuItem(value: () => showNearby(context, files: app.pane.selection, from: app.pane.conn), child: const Text('CloudShare')),
          PopupMenuItem(value: () => showShare(context), child: Text(tr('ipTransfer'))),
          PopupMenuItem(value: () => showLanScan(context), child: Text(tl('scan'))),
          PopupMenuItem(value: () => showSettings(context), child: Text(tr('settings'))),
        ],
      );

  Widget _progress() {
    final j = app.jobs.where((j) => j.state == JobState.running || j.state == JobState.paused).firstOrNull;
    if (j == null) return const _Incoming();
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => showTransfers(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${j.title}   ${jobStatus(j)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: jobValue(j), minHeight: 4, borderRadius: BorderRadius.circular(2)),
            ]),
          ),
          _tool(j.state == JobState.paused ? Icons.play_arrow : Icons.pause, tr(j.state == JobState.paused ? 'resume' : 'pause'), j.state == JobState.paused ? j.resume : j.pause),
          _tool(Icons.close, tr('cancel'), j.cancel),
        ]),
      ),
    );
  }
}


/// Files arriving from a nearby device.
class _Incoming extends StatelessWidget {
  const _Incoming();
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app.share,
        builder: (context, _) {
          final i = app.share.incoming;
          if (i == null) return const SizedBox();
          final all = i.offer.bytes;
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${tr('csReceiving', [i.offer.from])}   ${formatSize(i.bytes)} / ${formatSize(all)}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: all == 0 ? null : (i.bytes / all).clamp(0, 1).toDouble(), minHeight: 4, borderRadius: BorderRadius.circular(2)),
            ]),
          );
        },
      );
}

class _Divider extends StatefulWidget {
  const _Divider({required this.sideBySide, required this.move, required this.reset});
  final bool sideBySide;
  final void Function(double) move;
  final VoidCallback reset;
  @override
  State<_Divider> createState() => _DividerState();
}

class _DividerState extends State<_Divider> {
  bool _over = false, _held = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, h = widget.sideBySide, on = _over || _held;
    final thick = touchUi ? 16.0 : 8.0;
    return MouseRegion(
      cursor: h ? SystemMouseCursors.resizeColumn : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => setState(() => _held = true),
        onPanUpdate: (d) => widget.move(h ? d.delta.dx : d.delta.dy),
        onPanEnd: (_) => setState(() => _held = false),
        onPanCancel: () => setState(() => _held = false),
        onDoubleTap: widget.reset,
        child: SizedBox(
          width: h ? thick : null,
          height: h ? null : thick,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: h ? (on ? 4 : 2) : (on ? 56 : 36),
              height: h ? (on ? 56 : 36) : (on ? 4 : 2),
              decoration: BoxDecoration(color: on ? cs.primary : cs.outlineVariant, borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ),
      ),
    );
  }
}
