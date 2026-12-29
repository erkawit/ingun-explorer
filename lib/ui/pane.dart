import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/apps.dart';
import '../core/editor.dart';
import '../core/native.dart';
import '../core/natural.dart';
import '../core/share/handoff.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'band.dart';
import '../pick/menu.dart';
import 'burn.dart';
import 'cloud_text.dart';
import 'compress.dart';
import 'delete.dart';
import 'dialogs.dart';
import 'editor.dart';
import 'nearby.dart';
import 'open_with.dart';
import 'pin_text.dart';
import 'drag.dart';
import 'eject.dart';
import 'preview.dart';
import 'share.dart';
import 'unpack.dart';
import 'theme.dart';
import 'type_filter.dart';
import 'keys.dart';

final bool touchUi = Platform.isAndroid;

/// Opens a folder, or a file in its usual program or the one called [using].
Future<void> openEntry(BuildContext context, Pane pane, Entry e, {String? using}) async {
  if (e.isDir) return pane.go(pane.conn, e.path);
  if (pane.picking != null) return pane.picking!.open(e);
  if (using == null && unpacksHere(e)) return unpackSelection(context, pane, only: e);
  if (pane.conn != null) {
    // Remote files open from a temporary copy; big ones are better copied
    // on purpose.
    if (e.size > 200 * 1024 * 1024) return quickLook(context, pane);
    final dir = await Directory.systemTemp.createTemp('ingun');
    final r = await app.transfer([e], pane.conn, null, dir.path, move: false, record: false);
    if (r.pairs.isEmpty) return;
    if (!await app.openFile(r.pairs.first.$2, using)) {
      if (context.mounted) await _cannotOpen(context, using);
    } else if (using == editorId || using == null && app.editorFirst(e)) {
      app.say(tx('copy'));
    }
    return;
  }
  if (!await app.openFile(e.path, using) && context.mounted) await _cannotOpen(context, using);
}

Future<void> _cannotOpen(BuildContext context, String? using) async =>
    using == editorId ? await showMissingEditor(context) : app.say(tr('cannotOpen'));

Future<void> showItemMenu(BuildContext context, Pane pane, Offset at) async {
  if (pane.picking != null) return showPickMenu(context, pane, at);
  final s = pane.selection;
  final tab = app.tab;
  final one = s.length == 1 ? s.first : null;
  final bin = s.isNotEmpty && canTrash(pane);
  final canPaste = !pane.isHome && (app.clip != null || !Platform.isAndroid);
  final faint = Theme.of(context).colorScheme.onSurfaceVariant;
  Widget row(String label, Widget icon, String? keys) => Row(children: [
        icon,
        const SizedBox(width: 12),
        Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis)),
        if (keys != null && !touchUi) Text(keysText(keys), style: TextStyle(fontSize: 12, color: faint)),
      ]);
  PopupMenuItem<VoidCallback> entry(Widget child, VoidCallback f) => PopupMenuItem(value: f, height: touchUi ? 46 : 34, child: child);
  PopupMenuItem<VoidCallback> item(String label, IconData icon, VoidCallback f, {String? keys, Color? color}) =>
      entry(row(label, Icon(icon, size: 18, color: color ?? faint), keys), f);
  PopupMenuItem<VoidCallback> pinItem(String path) => app.isPinned(pane.conn, path)
      ? item(tp('unpin'), Icons.push_pin, () => app.unpin(pane.conn, path))
      : item(tp('pin'), Icons.push_pin_outlined, () {
          if (app.pin(pane.conn, [path])) app.say(tp('done'));
        });
  final f = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
    constraints: const BoxConstraints(minWidth: 260, maxWidth: 340),
    items: [
      if (canUnpack(s)) item(tu('unpack'), Icons.unarchive_outlined, () => unpackSelection(context, pane)),
      if (one != null) ...[
        // An archive opens by unpacking it, which is above.
        if (unpacksHere(one))
          item(to('openOther'), Icons.apps, () => chooseApp(context, pane, one))
        else if (Native.supported && opensInApp(one)) ...[
          entry(
              UsualApp(
                  entry: one,
                  remote: pane.conn != null,
                  builder: (a) => a == null
                      ? row(tr('open'), Icon(Icons.open_in_new, size: 18, color: faint), 'Enter')
                      : row(to('openWith', [a.name]), AppIcon(app: a, size: 18), 'Enter')),
              () => openEntry(context, pane, one)),
          if (app.editor && editorOffers(one) && !app.editorFirst(one))
            item(to('openWith', [editorName]), Icons.edit_note, () => openEntry(context, pane, one, using: editorId)),
          item(to('openOther'), Icons.apps, () => chooseApp(context, pane, one)),
        ] else
          item(tr('open'), Icons.open_in_new, () => openEntry(context, pane, one), keys: 'Enter'),
        if (one.isDir) item(tr('openNewTab'), Icons.tab, () => app.openTab(pane.conn, one.path)),
        if (one.isDir)
          item(tr('openOther'), Icons.vertical_split_outlined, () {
            if (!tab.dual) app.toggleDual();
            unawaited((identical(tab.left, pane) ? tab.right : tab.left).go(pane.conn, one.path));
          }),
        if (one.isDir && app.canPin(pane.conn)) pinItem(one.path),
        item(tr('quickLook'), Icons.visibility_outlined, () => quickLook(context, pane), keys: 'Space'),
        const PopupMenuDivider(),
      ],
      if (s.isNotEmpty) ...[
        item(tr('copy'), Icons.copy, () => app.setClip(pane, false), keys: 'Ctrl+C'),
        item(tr('cut'), Icons.cut, () => app.setClip(pane, true), keys: 'Ctrl+X'),
      ],
      if (canPaste) item(tr('paste'), Icons.paste, () => pasteInto(context, pane), keys: 'Ctrl+V'),
      if (s.isNotEmpty && tab.dual && !_opposite(pane).isHome) ...[
        item(tr('copyOther'), Icons.east, () => _toOther(context, pane, false), keys: 'F5'),
        item(tr('moveOther'), Icons.drive_file_move_outlined, () => _toOther(context, pane, true), keys: 'F6'),
      ],
      if (s.isNotEmpty) ...[
        const PopupMenuDivider(),
        // Deleting stays last, away from what is used most.
        for (final (label, icon, color, run) in shareActions)
          if (icon != Icons.copy)
            item(run == compressSelection ? label : '${tr('share')}: $label', icon, () => run(context, pane), color: color),
        if (pane.conn == null && compressTasks(s).isNotEmpty)
          entry(
              Row(children: [
                Expanded(child: row('IngUn Compress', Icon(Icons.inventory_2_outlined, size: 18, color: faint), null)),
                Icon(Icons.chevron_right, size: 18, color: faint),
              ]),
              () => showCompressMenu(context, s, at)),
        for (final (label, icon, run) in burnActions(pane)) item(label, icon, () => run(context, pane)),
        const PopupMenuDivider(),
        item(tr(s.length > 1 ? 'batchRename' : 'rename'), Icons.drive_file_rename_outline, () => renameSelection(context, pane), keys: 'F2'),
        item(tr('csSend'), Icons.wifi_tethering, () => showNearby(context, files: s, from: pane.conn)),
        if (bin) item(toTrashLabel, Icons.delete_outline, () => confirmDelete(context, pane), keys: 'Del'),
        item('${tr('deleteForever')}…', Icons.delete_forever_outlined, () => confirmDelete(context, pane, forever: true),
            keys: bin ? 'Shift+Del' : 'Del', color: Theme.of(context).colorScheme.error),
      ] else if (!pane.isHome) ...[
        item(tr('newFolder'), Icons.create_new_folder_outlined, () => newFolderIn(context, pane), keys: 'Ctrl+Shift+N'),
        if (canCreateFile(pane))
          entry(
              Row(children: [
                Expanded(child: row(tx('create'), Icon(Icons.note_add_outlined, size: 18, color: faint), null)),
                Icon(Icons.chevron_right, size: 18, color: faint),
              ]),
              () => showNewFileMenu(context, pane, at)),
        item(tr('selectAll'), Icons.select_all, pane.selectAll, keys: 'Ctrl+A'),
        item(tr('refresh'), Icons.refresh, pane.refresh, keys: 'Ctrl+R'),
        if (app.canPin(pane.conn)) pinItem(pane.path),
      ],
    ],
  );
  f?.call();
}

Pane _opposite(Pane x) => identical(app.tab.left, x) ? app.tab.right : app.tab.left;

Future<void> _toOther(BuildContext context, Pane pane, bool move) async {
  final o = _opposite(pane);
  if (o.isHome || !app.tab.dual) return;
  await sendFiles(context, pane.selection, pane.conn, o.conn, o.path, move: move);
}

Future<void> sendToOther(BuildContext context, {required bool move}) => _toOther(context, app.pane, move);

int gridColumns(Pane pane) {
  final b = pane.scroll.hasClients ? pane.scroll.position.context.storageContext.findRenderObject() as RenderBox? : null;
  return b == null ? 1 : ((b.size.width - 16 + 4) / 128).ceil().clamp(1, 99);
}

/// Selects by keyboard, and scrolls to what was selected.
void selectRow(BuildContext context, Pane pane, int i, {bool range = false}) {
  pane.click(i, range: range);
  if (!pane.scroll.hasClients) return;
  final h = app.grid ? 96 + 38 * MediaQuery.textScalerOf(context).scale(1) : PaneView.rowHeight(context);
  final top = (app.grid ? i ~/ gridColumns(pane) : i) * h;
  final v = pane.scroll.position;
  if (top < v.pixels) {
    v.jumpTo(top);
  } else if (top + h > v.pixels + v.viewportDimension) {
    v.jumpTo((top + h - v.viewportDimension).clamp(0, v.maxScrollExtent));
  }
}

class PaneView extends StatelessWidget {
  const PaneView({super.key, required this.pane, required this.side});
  final Pane pane;
  final int side;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: pane,
      builder: (context, _) {
        final active = !app.tab.dual || app.tab.active == side;
        return Listener(
          onPointerDown: (e) {
            app.activate(side);
            if (e.buttons == kBackMouseButton) pane.back();
            if (e.buttons == kForwardMouseButton) pane.forward();
          },
          child: Container(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: app.tab.dual && active ? cs.primary.withValues(alpha: 0.7) : cs.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: DropZone(
              radius: 10,
              target: () => pane.isHome || pane.picking != null ? null : (pane.conn, pane.path),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                PathBar(pane: pane),
                const Divider(),
                Expanded(child: _body(context)),
                if (!pane.isHome) _status(context),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _status(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = pane.selection;
    final bytes = s.fold(0, (a, e) => a + e.size);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Text(
        s.isEmpty
            ? tr('items', ['${pane.entries.length}'])
            : '${tr('selected', ['${s.length}'])}${bytes > 0 ? '  ·  ${formatSize(bytes)}' : ''}',
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (pane.isHome) return HomeView(pane: pane);
    if (pane.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.cloud_off_outlined, size: 44, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(pane.error!, textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: pane.refresh, child: Text(tr('retry'))),
          ]),
        ),
      );
    }
    if (pane.loading && pane.entries.isEmpty) return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    final empty = pane.entries.isEmpty;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: pane.clearSelection,
      onSecondaryTapUp: (d) {
        pane.clearSelection();
        showItemMenu(context, pane, d.globalPosition);
      },
      child: empty
          ? Center(child: Text(tr(pane.filter.isEmpty ? 'emptyFolder' : 'noResults'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)))
          : app.grid
              ? _grid(context)
              : Column(children: [if (!tall(context)) const _Header(), Expanded(child: _list(context))]),
    );
  }

  Widget _list(BuildContext context) {
    final height = rowHeight(context);
    return Scrollbar(
      controller: pane.scroll,
      child: _band(
        (area, _) => rowsIn(area, height, pane.entries.length),
        ListView.builder(
          controller: pane.scroll,
          // A fixed height lets a folder of any size scroll at full speed.
          itemExtent: height,
          itemCount: pane.entries.length,
          itemBuilder: (context, i) => _Item(key: ValueKey(pane.entries[i].path), pane: pane, index: i),
        ),
      ),
    );
  }

  Widget _band(Iterable<int> Function(Rect area, double width) hits, Widget list) =>
      touchUi || !(pane.picking?.request.many ?? true) ? list : SelectionBand(pane: pane, hits: hits, child: list);

  /// Two lines per file in a narrow window, where the columns do not fit.
  static bool tall(BuildContext context) => MediaQuery.sizeOf(context).width < 700;

  static double rowHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return touchUi || tall(context) ? 22 + 34 * scale : 10 + 22 * scale;
  }

  Widget _grid(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final layout = SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 124, mainAxisExtent: 92 + 38 * scale, crossAxisSpacing: 4, mainAxisSpacing: 4);
    return Scrollbar(
      controller: pane.scroll,
      child: _band(
        (area, width) => tilesIn(area, layout, 8, width, pane.entries.length),
        GridView.builder(
          controller: pane.scroll,
          padding: const EdgeInsets.all(8),
          gridDelegate: layout,
          itemCount: pane.entries.length,
          itemBuilder: (context, i) => _Item(key: ValueKey(pane.entries[i].path), pane: pane, index: i, tile: true),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final cs = Theme.of(context).colorScheme;
        Widget cell(SortKey k, String label, {double? width, bool end = false}) {
          final w = InkWell(
            onTap: () => app.setView(() {
              if (app.sort == k) {
                app.sortDesc = !app.sortDesc;
              } else {
                app.sort = k;
                app.sortDesc = k == SortKey.size || k == SortKey.modified;
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
                if (app.sort == k) Icon(app.sortDesc ? Icons.arrow_drop_down : Icons.arrow_drop_up, size: 16, color: cs.primary),
              ]),
            ),
          );
          return width == null ? Expanded(child: w) : SizedBox(width: width, child: w);
        }

        final c = _Columns.of(context, box.maxWidth);
        return Container(
          padding: const EdgeInsets.only(left: 34, right: 12),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
          child: Row(children: [
            cell(SortKey.name, tr('name')),
            if (c.type > 0) cell(SortKey.type, tr('type'), width: c.type),
            if (c.size > 0) cell(SortKey.size, tr('size'), width: c.size, end: true),
            if (c.date > 0) cell(SortKey.modified, tr('modified'), width: c.date),
          ]),
        );
      });
}

class _Columns {
  _Columns(this.type, this.size, this.date);
  final double type, size, date;

  /// Columns give way one by one as the pane narrows, so names stay readable.
  static _Columns of(BuildContext context, double w) {
    final s = MediaQuery.textScalerOf(context).scale(1);
    return _Columns(w > 640 * s ? 84 * s : 0, w > 340 * s ? 92 * s : 0, w > 470 * s ? 146 * s : 0);
  }
}

class _Item extends StatefulWidget {
  const _Item({super.key, required this.pane, required this.index, this.tile = false});
  final Pane pane;
  final int index;
  final bool tile;
  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  bool _hover = false;
  int _lastTap = 0;
  bool _late = false;
  final _iconKey = GlobalKey(), _nameKey = GlobalKey();

  Pane get pane => widget.pane;

  void _tap(Entry e) {
    final k = HardwareKeyboard.instance;
    if (touchUi) {
      if (pane.selected.isNotEmpty) {
        pane.click(widget.index, toggle: true);
      } else {
        openEntry(context, pane, e);
      }
      return;
    }
    // Own double-click timing: the built-in one delays every single click.
    final now = DateTime.now().millisecondsSinceEpoch;
    final twice = now - _lastTap < 450;
    _lastTap = twice ? 0 : now;
    if (twice && !commandDown && !k.isShiftPressed) {
      openEntry(context, pane, e);
      return;
    }
    if (_late && !twice) {
      pane.click(widget.index);
    }
  }

  /// A selected item moves from anywhere on it. Any other moves by its icon or
  /// its name; pulling on the empty part draws a selection instead.
  bool _grabs(Entry e, Offset at) {
    if (touchUi || pane.selected.contains(e.path)) return true;
    final parts = [_iconKey, _nameKey].map((k) => k.currentContext?.findRenderObject()).whereType<RenderBox>();
    return parts.isEmpty || parts.any((b) => (Offset.zero & b.size).inflate(4).contains(b.globalToLocal(at)));
  }

  void _down(PointerDownEvent ev, Entry e) {
    if (touchUi) return;
    final k = HardwareKeyboard.instance;
    if (ev.buttons == kMiddleMouseButton) {
      if (e.isDir && pane.picking == null) app.openTab(pane.conn, e.path);
      return;
    }
    _late = false;
    if (ev.buttons != kPrimaryButton) return;
    if ((commandDown || k.isShiftPressed) && (pane.picking?.request.many ?? true)) {
      pane.click(widget.index, toggle: commandDown, range: k.isShiftPressed);
    } else if (pane.selected.contains(e.path)) {
      // Pressing inside a selection may start a drag of all of it; only a
      // finished click narrows it down.
      _late = true;
    } else {
      pane.click(widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index >= pane.entries.length) return const SizedBox();
    final e = pane.entries[widget.index];
    final cs = Theme.of(context).colorScheme;
    final sel = pane.selected.contains(e.path);
    final cut = app.clip?.cut == true && app.clip!.conn?.id == pane.conn?.id && app.clip!.entries.any((x) => x.path == e.path);
    final Widget inner = widget.tile ? _tile(e, cs) : (PaneView.tall(context) ? _tall(e, cs, sel) : _row(e, cs));
    Widget w = AnimatedContainer(
      duration: Duration.zero,
      margin: widget.tile ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: sel ? cs.primary.withValues(alpha: 0.16) : (_hover ? cs.onSurface.withValues(alpha: 0.05) : null),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Opacity(opacity: cut || e.hidden ? 0.5 : 1, child: inner),
    );
    if (e.isDir && pane.picking == null) w = DropZone(radius: 6, target: () => (pane.conn, e.path), child: w);
    w = FileDrag(
      grabs: (at) => _grabs(e, at),
      // Asked for before onStart has selected an unselected row.
      files: () => DragFiles.lazy(
          () => pane.selected.contains(e.path) ? pane.selection : [if (touchUi) ...pane.selection, e], pane.conn),
      onStart: () {
        if (!pane.selected.contains(e.path)) {
          touchUi && pane.selected.isNotEmpty ? pane.click(widget.index, toggle: true) : pane.click(widget.index);
        }
        if (touchUi) HapticFeedback.selectionClick();
      },
      child: w,
    );
    return Semantics(
      selected: sel,
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Listener(
          onPointerDown: (ev) => _down(ev, e),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tap(e),
            onSecondaryTapUp: (d) {
              if (!sel) pane.click(widget.index);
              showItemMenu(context, pane, d.globalPosition);
            },
            child: w,
          ),
        ),
      ),
    );
  }

  Widget _icon(Entry e, double size) {
    if (pane.conn == null && !e.isDir && (touchUi || widget.tile)) return SizedBox.square(dimension: size, child: Center(child: FileThumb(entry: e, local: true, size: size)));
    final (i, c) = iconFor(e, Theme.of(context).colorScheme);
    return SizedBox.square(dimension: size, child: Icon(i, size: widget.tile ? size * 0.8 : size, color: c));
  }

  Widget _row(Entry e, ColorScheme cs) => LayoutBuilder(builder: (context, box) {
        final c = _Columns.of(context, box.maxWidth);
        final dim = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant);
        Widget cell(double w, String t, {bool end = false}) => SizedBox(
            width: w,
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(t, style: dim, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: end ? TextAlign.right : null)));
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            KeyedSubtree(key: _iconKey, child: _icon(e, touchUi ? 30 : 20)),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(e.name, key: _nameKey, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
              ),
            ),
            if (c.type > 0) cell(c.type, e.isDir ? tr('folder') : e.ext.toUpperCase()),
            if (c.size > 0) cell(c.size, e.isDir ? '' : formatSize(e.size), end: true),
            if (c.date > 0) cell(c.date, formatDate(e.modified)),
          ]),
        );
      });

  Widget _tall(Entry e, ColorScheme cs, bool sel) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          sel ? SizedBox.square(dimension: 38, child: Icon(Icons.check_circle, color: cs.primary)) : _icon(e, 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
              Text([if (!e.isDir) formatSize(e.size), if (e.modified > 0) formatDate(e.modified)].join('  ·  '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ]),
          ),
          Builder(
            builder: (b) => IconButton(
              tooltip: tr('more'),
              icon: Icon(Icons.more_vert, size: 20, color: cs.onSurfaceVariant),
              onPressed: () {
                if (!sel) pane.click(widget.index);
                final r = b.findRenderObject()! as RenderBox;
                showItemMenu(context, pane, r.localToGlobal(r.size.center(Offset.zero)));
              },
            ),
          ),
        ]),
      );

  Widget _tile(Entry e, ColorScheme cs) => Tooltip(
        message: touchUi ? '' : e.name,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(children: [
            Expanded(child: LayoutBuilder(builder: (_, b) => Center(child: KeyedSubtree(key: _iconKey, child: _icon(e, b.maxHeight.clamp(20, 200)))))),
            const SizedBox(height: 4),
            Text(e.name, key: _nameKey, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, height: 1.25)),
          ]),
        ),
      );
}

/// Clickable path; a click on the empty part turns it into a text field.
class PathBar extends StatefulWidget {
  const PathBar({super.key, required this.pane});
  final Pane pane;
  @override
  State<PathBar> createState() => PathBarState();
}

class PathBarState extends State<PathBar> {
  bool _edit = false;
  static Pane? editRequest;
  Pane get pane => widget.pane;

  Future<void> _submit(String t) async {
    setState(() => _edit = false);
    t = t.trim().replaceAll('"', '');
    if (t.isEmpty) return pane.go(null, '');
    if (pane.conn != null) return pane.go(pane.conn, t.startsWith('/') ? t : '/$t');
    if (Platform.isWindows && RegExp(r'^[A-Za-z]:$').hasMatch(t)) t = '$t\\';
    final e = await pane.vfs.stat(t);
    if (e == null) {
      app.say('${tr('noResults')}: $t');
    } else if (e.isDir) {
      await pane.go(null, t);
    } else {
      await pane.go(null, p.dirname(t), select: t);
    }
  }

  List<(String, String)> _parts() {
    if (pane.isHome) return [];
    final out = <(String, String)>[];
    if (pane.conn != null) {
      out.add((pane.conn!.label, '/'));
      var at = '';
      for (final s in pane.path.split('/').where((s) => s.isNotEmpty)) {
        at = '$at/$s';
        out.add((s, at));
      }
      return out;
    }
    final vol = app.volumes.where((v) => pane.path == v.path || p.isWithin(v.path, pane.path)).fold<Volume?>(null, (a, b) => a == null || b.path.length > a.path.length ? b : a);
    if (vol != null) {
      out.add((vol.label, vol.path));
      if (pane.path == vol.path) return out;
      var at = vol.path;
      for (final s in p.split(p.relative(pane.path, from: vol.path))) {
        at = p.join(at, s);
        out.add((s, at));
      }
      return out;
    }
    var at = '';
    for (final s in p.split(pane.path)) {
      at = at.isEmpty ? s : p.join(at, s);
      out.add((s, at));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (identical(editRequest, pane)) {
      editRequest = null;
      _edit = true;
    }
    Widget nav(IconData i, String tip, VoidCallback? f) => IconButton(
        tooltip: tip,
        visualDensity: touchUi ? null : VisualDensity.compact,
        iconSize: 18,
        onPressed: f,
        icon: Icon(i));
    final parts = _parts();
    return SizedBox(
      height: touchUi ? 48 : 38,
      child: LayoutBuilder(builder: (context, box) => Row(children: [
        if (!touchUi) ...[
          const SizedBox(width: 4),
          nav(Icons.arrow_back, tr('back'), pane.canBack ? pane.back : null),
          nav(Icons.arrow_forward, tr('forward'), pane.canForward ? pane.forward : null),
        ],
        nav(Icons.arrow_upward, tr('up'), pane.isHome ? null : pane.up),
        Expanded(
          child: _edit
              ? Focus(
                  onFocusChange: (f) {
                    if (!f && mounted) setState(() => _edit = false);
                  },
                  child: TextFormField(
                      autofocus: true,
                      initialValue: pane.path,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 7)),
                      onFieldSubmitted: _submit),
                )
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _edit = true),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(children: [
                      _crumb(tr('thisDevice'), () => pane.go(null, ''), last: parts.isEmpty, target: null, icon: pane.conn == null ? null : Icons.dns_outlined),
                      for (var i = 0; i < parts.length; i++) ...[
                        Icon(Icons.chevron_right, size: 15, color: cs.onSurfaceVariant),
                        _crumb(parts[i].$1, () => pane.go(pane.conn, parts[i].$2), last: i == parts.length - 1, target: parts[i].$2),
                      ],
                    ]),
                    ),
                  ),
                ),
        ),
        if (pane.loading) const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))),
        if (!pane.isHome && pane.types.isNotEmpty) TypeFilter(pane: pane, room: box.maxWidth),
        nav(Icons.refresh, tr('refresh'), pane.refresh),
        const SizedBox(width: 2),
      ])),
    );
  }

  Widget _crumb(String t, VoidCallback f, {required bool last, String? target, IconData? icon}) {
    final cs = Theme.of(context).colorScheme;
    final w = InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: f,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: touchUi ? 10 : 5),
        child: Text(t, style: TextStyle(fontSize: 13, fontWeight: last ? FontWeight.w600 : null, color: last ? cs.onSurface : cs.onSurfaceVariant)),
      ),
    );
    return target == null || last || pane.picking != null ? w : DropZone(radius: 6, target: () => (pane.conn, target), child: w);
  }
}

String _where(ConnSpec c) => switch (c.kind) {
      ConnKind.dav => c.host,
      _ when c.kind.signsIn => c.user,
      ConnKind.peer => 'IP  ${c.host}:${c.port}',
      _ => '${c.kind.name.toUpperCase()}  ${c.host}:${c.port}',
    };

/// Start page: drives, folders and saved connections.
class HomeView extends StatelessWidget {
  const HomeView({super.key, required this.pane});
  final Pane pane;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(t, style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant, fontSize: 13)));
    Widget card(IconData i, String title, String? sub, VoidCallback f, {double? fill, (ConnSpec?, String)? drop, Widget? trailing}) => DropZone(
          radius: 10,
          target: () => drop,
          child: Material(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: f,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Icon(i, color: cs.primary, size: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
                      if (fill != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: LinearProgressIndicator(
                                value: fill, minHeight: 4, borderRadius: BorderRadius.circular(2), color: fill > 0.92 ? cs.error : cs.primary, backgroundColor: cs.outlineVariant)),
                      if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                  ),
                  ?trailing,
                ]),
              ),
            ),
          ),
        );
    Widget wrap(List<Widget> cards) => LayoutBuilder(builder: (_, b) {
          final n = (b.maxWidth / 230).floor().clamp(1, 5);
          return Wrap(spacing: 8, runSpacing: 8, children: [for (final c in cards) SizedBox(width: (b.maxWidth - 8 * (n - 1)) / n - 0.01, child: c)]);
        });
    return ListView(padding: const EdgeInsets.fromLTRB(14, 0, 14, 20), children: [
      // Another program that chooses files takes them from this device only.
      if ([for (final x in app.pins) if (x.conn == null || pane.picking == null) x] case final pins when pins.isNotEmpty) ...[
        head(tp('pinned')),
        wrap([for (final x in pins) card(pinIcon(x), app.folderName(x.conn, x.path), x.conn == null ? x.path : _where(x.conn!), () => pane.go(x.conn, x.path), drop: (x.conn, x.path))]),
      ],
      if (app.volumes.isNotEmpty) ...[
        head(tr('thisDevice')),
        wrap([
          for (final v in app.volumes)
            card(volumeIcon(v), v.label,
                v.total == 0 ? null : tr('freeOf', [formatSize(v.free), formatSize(v.total)]), () => pane.go(null, v.path),
                fill: v.total == 0 ? null : 1 - v.free / v.total, drop: (null, v.path), trailing: canEject(v) ? EjectButton(v) : null),
        ]),
      ],
      if (app.places.isNotEmpty) ...[
        head(tr('places')),
        wrap([for (final e in app.places.entries) card(placeIcon(e.key), tr(e.key), null, () => pane.go(null, e.value), drop: (null, e.value))]),
      ],
      if (pane.picking == null || app.clouds.isNotEmpty) ...[
        head(tcl('clouds')),
        wrap([
          for (final x in app.clouds) card(Icons.cloud_done_outlined, x.label, tcl('here'), () => pane.go(null, x.path), drop: (null, x.path)),
          if (pane.picking == null) ...[
            for (final c in app.connections)
              if (c.kind.cloud)
                card(connIcon(c), c.label, _where(c), () => pane.go(c, c.startPath), drop: (c, c.startPath), trailing: app.connected(c) ? DisconnectButton(c) : null),
            card(Icons.add, tcl('add'), null, () => showDialog<void>(context: context, builder: (_) => const ConnectionDialog(kind: ConnKind.dav))),
          ],
        ]),
      ],
      if (pane.picking == null) ...[head(tr('connections')),
      wrap([
        for (final c in app.connections)
          if (!c.kind.cloud) card(connIcon(c), c.label, _where(c), () => pane.go(c, c.startPath), trailing: app.connected(c) ? DisconnectButton(c) : null),
        card(Icons.add, tr('addConnection'), null, () => showDialog<void>(context: context, builder: (_) => const ConnectionDialog())),
      ])],
    ]);
  }
}

IconData connIcon(ConnSpec c) => switch (c.kind) {
      ConnKind.smb => Icons.lan_outlined,
      ConnKind.ftp => Icons.dns_outlined,
      ConnKind.peer => Icons.devices_outlined,
      _ => Icons.cloud_outlined,
    };

IconData pinIcon(Pin x) => x.conn != null ? connIcon(x.conn!) : (app.clouds.any((c) => c.path == x.path) ? Icons.cloud_done_outlined : Icons.folder_outlined);

IconData placeIcon(String k) => switch (k) {
      'home' => Icons.home_outlined,
      'desktop' => Icons.desktop_windows_outlined,
      'documents' => Icons.description_outlined,
      'downloads' => Icons.download_outlined,
      'pictures' => Icons.image_outlined,
      'camera' => Icons.photo_camera_outlined,
      'music' => Icons.music_note_outlined,
      'videos' => Icons.movie_outlined,
      'applications' => Icons.apps,
      _ => Icons.folder_outlined,
    };
