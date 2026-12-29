import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/native.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'cloud_text.dart';
import 'dialogs.dart';
import 'drag.dart';
import 'eject.dart';
import 'lan_scan.dart';
import 'lan_text.dart';
import 'nearby.dart';
import 'pane.dart';
import 'pin_text.dart';
import 'sheets.dart';

/// Workspaces, vertical tabs, places and connections. The same column serves
/// as the drawer on phones.
class Sidebar extends StatelessWidget {
  const Sidebar({super.key, this.onPick});

  /// Closes the drawer after a choice.
  final VoidCallback? onPick;

  void _go(ConnSpec? c, String path) {
    app.pane.go(c, path);
    onPick?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Rows that take files stay on top of this zone; anywhere else on the
    // sidebar, a dropped folder is pinned.
    return DropZone(
      target: () => (_pinHere, '/'),
      accept: pinnable,
      onFiles: (f) async => app.say(tp(app.pin(f.conn, [for (final e in f.entries) e.path]) ? 'done' : 'already')),
      // On a wide window nothing above rebuilds this column.
      child: ListenableBuilder(listenable: app, builder: (context, _) => _column(context, cs)),
    );
  }

  Widget _column(BuildContext context, ColorScheme cs) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _workspace(context),
      const _PinHere(),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
          _title(context, tr('tabs'), Icons.add, tr('newTab'), () {
            app.openTab();
            onPick?.call();
          }),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: app.ws.tabs.length,
            onReorderItem: app.moveTab,
            itemBuilder: (context, i) {
              final t = app.ws.tabs[i];
              return ListenableBuilder(
                key: ObjectKey(t),
                listenable: Listenable.merge([t.left, t.right]),
                builder: (context, _) {
                  final on = i == app.ws.active;
                  final label = t.dual ? '${t.left.title}  |  ${t.right.title}' : t.left.title;
                  final row = _Row(
                    icon: t.pane.isHome ? Icons.home_outlined : (t.pane.conn != null ? connIcon(t.pane.conn!) : (t.dual ? Icons.vertical_split_outlined : Icons.folder_outlined)),
                    label: label,
                    selected: on,
                    onTap: () {
                      app.showTab(i);
                      onPick?.call();
                    },
                    onMiddle: () => app.closeTab(i),
                    trailing: IconButton(
                        tooltip: tr('closeTab'),
                        visualDensity: VisualDensity.compact,
                        constraints: BoxConstraints.tightFor(width: touchUi ? 40 : 24, height: touchUi ? 40 : 24),
                        padding: EdgeInsets.zero,
                        iconSize: 15,
                        onPressed: () => app.closeTab(i),
                        icon: const Icon(Icons.close)),
                    drop: () => t.pane.isHome ? null : (t.pane.conn, t.pane.path),
                  );
                  return touchUi ? ReorderableDelayedDragStartListener(index: i, child: row) : ReorderableDragStartListener(index: i, child: row);
                },
              );
            },
          ),
          _title(context, tp('pinned')),
          if (app.pins.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
              child: Text(tp('hint'), style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: app.pins.length,
            onReorderItem: app.movePin,
            itemBuilder: (context, i) {
              final x = app.pins[i];
              final row = Tooltip(
                message: touchUi ? '' : '${x.conn == null ? '' : '${x.conn!.label}  '}${x.path}',
                child: _Row(
                  icon: pinIcon(x),
                  label: app.folderName(x.conn, x.path),
                  selected: app.pane.path == x.path && app.pane.conn?.id == x.conn?.id,
                  onTap: () => _go(x.conn, x.path),
                  drop: () => (x.conn, x.path),
                  // Folders brought here are to be pinned, not moved inside.
                  accept: (d) => !pinnable(d),
                  trailing: IconButton(
                      tooltip: tp('unpin'),
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints.tightFor(width: touchUi ? 40 : 24, height: touchUi ? 40 : 24),
                      padding: EdgeInsets.zero,
                      iconSize: 15,
                      onPressed: () => app.unpin(x.conn, x.path),
                      icon: Icon(Icons.push_pin, color: cs.onSurfaceVariant)),
                ),
              );
              final key = ValueKey((x.conn?.id, x.path));
              return touchUi ? ReorderableDelayedDragStartListener(key: key, index: i, child: row) : ReorderableDragStartListener(key: key, index: i, child: row);
            },
          ),
          _title(context, tr('places')),
          _Row(icon: Icons.computer, label: tr('thisDevice'), onTap: () => _go(null, '')),
          for (final e in app.places.entries) _Row(icon: placeIcon(e.key), label: tr(e.key), onTap: () => _go(null, e.value), drop: () => (null, e.value)),
          for (final v in app.volumes)
            _Row(icon: volumeIcon(v), label: v.label, onTap: () => _go(null, v.path), drop: () => (null, v.path), trailing: canEject(v) ? EjectButton(v) : null),
          _Row(
              icon: Icons.delete_outline,
              label: tr(Platform.isWindows ? 'recycleBin' : 'trash'),
              onTap: () {
                onPick?.call();
                Platform.isWindows || Platform.isMacOS ? Native.openRecycleBin() : showTrash(context);
              }),
          _title(context, tcl('clouds'), Icons.add, tcl('add'),
              () => showDialog<void>(context: context, builder: (_) => const ConnectionDialog(kind: ConnKind.dav))),
          for (final x in app.clouds)
            Tooltip(
              message: touchUi ? '' : x.path,
              child: _Row(icon: Icons.cloud_done_outlined, label: x.label, onTap: () => _go(null, x.path), drop: () => (null, x.path), trailing: _pinButton(context, null, x.path)),
            ),
          for (final c in app.connections)
            if (c.kind == ConnKind.dav) _connection(context, c),
          _title(context, tr('connections'), Icons.add, tr('addConnection'),
              () => showDialog<void>(context: context, builder: (_) => const ConnectionDialog())),
          for (final c in app.connections)
            if (c.kind != ConnKind.dav) _connection(context, c),
          _title(context, 'CloudShare'),
          ListenableBuilder(
            listenable: app.share,
            builder: (context, _) => Column(children: [
              for (final d in app.share.devices)
                _Row(
                  icon: systemIcon(d.system),
                  label: d.name,
                  onTap: () {
                    onPick?.call();
                    final s = app.pane.selection;
                    s.isEmpty ? showNearby(context) : app.share.send(d, s, app.pane.conn);
                  },
                  drop: () => (_nearby, '/'),
                  onFiles: (f) => app.share.send(d, f.entries, f.conn),
                ),
              _Row(
                  icon: Icons.radar,
                  label: tr('nearby'),
                  selected: app.share.on,
                  onTap: () {
                    onPick?.call();
                    showNearby(context);
                  }),
            ]),
          ),
          _Row(
              icon: Icons.lan_outlined,
              label: tr('ipTransfer'),
              selected: app.server != null,
              onTap: () {
                onPick?.call();
                showShare(context);
              }),
          _Row(
              icon: Icons.travel_explore,
              label: tl('scan'),
              onTap: () {
                onPick?.call();
                showLanScan(context);
              }),
        ]),
      ),
      const Divider(),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: _Row(
            icon: Icons.settings_outlined,
            label: tr('settings'),
            onTap: () {
              onPick?.call();
              showSettings(context);
            }),
      ),
    ]);
  }

  Widget _connection(BuildContext context, ConnSpec c) {
    final cs = Theme.of(context).colorScheme;
    return _Row(
        icon: connIcon(c),
        label: c.label,
        onTap: () => _go(c, c.startPath),
        drop: () => (c, c.startPath),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (c.kind == ConnKind.dav) _pinButton(context, c, c.startPath),
          if (app.connected(c)) DisconnectButton(c),
          PopupMenuButton<int>(
          tooltip: tr('more'),
          iconSize: 16,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 140),
          itemBuilder: (_) => [PopupMenuItem(value: 0, child: Text(tr('edit'))), PopupMenuItem(value: 1, child: Text(tr('remove')))],
          onSelected: (v) => v == 0 ? showDialog<void>(context: context, builder: (_) => ConnectionDialog(edit: c)) : app.removeConnection(c),
          child: Icon(Icons.more_horiz, size: 16, color: cs.onSurfaceVariant),
          ),
        ]),
      );
  }

  /// Pins a cloud drive or takes the pin off again.
  Widget _pinButton(BuildContext context, ConnSpec? c, String path) {
    final on = app.isPinned(c, path);
    return IconButton(
        tooltip: tp(on ? 'unpin' : 'pin'),
        visualDensity: VisualDensity.compact,
        constraints: BoxConstraints.tightFor(width: touchUi ? 40 : 24, height: touchUi ? 40 : 24),
        padding: EdgeInsets.zero,
        iconSize: 15,
        onPressed: () => on ? app.unpin(c, path) : app.pin(c, [path]),
        icon: Icon(on ? Icons.push_pin : Icons.push_pin_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant));
  }

  Widget _workspace(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<int>(
      tooltip: tr('workspaces'),
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (var i = 0; i < app.workspaces.length; i++)
          PopupMenuItem(value: i, child: Row(children: [SizedBox(width: 26, child: i == app.workspace ? Icon(Icons.check, size: 16, color: cs.primary) : null), Text(app.workspaces[i].name)])),
        const PopupMenuDivider(),
        PopupMenuItem(value: -1, child: Text(tr('newWorkspace'))),
        PopupMenuItem(value: -2, child: Text(tr('rename'))),
        if (app.workspaces.length > 1) PopupMenuItem(value: -3, child: Text(tr('remove'))),
      ],
      onSelected: (v) async {
        if (v >= 0) app.showWorkspace(v);
        if (v == -1) {
          final n = await askName(context, tr('newWorkspace'), '${tr('workspaces')} ${app.workspaces.length + 1}');
          if (n != null) app.addWorkspace(n);
          return;
        }
        if (v == -2 && context.mounted) {
          final n = await askName(context, tr('rename'), app.ws.name);
          if (n != null) app.change(() => app.ws.name = n);
        }
        if (v == -3) app.removeWorkspace(app.workspace);
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
        child: Row(children: [
          Image.asset('assets/icon.png', width: 26, height: 26, filterQuality: FilterQuality.medium),
          const SizedBox(width: 10),
          Expanded(child: Text(app.ws.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          Icon(Icons.unfold_more, size: 18, color: cs.onSurfaceVariant),
        ]),
      ),
    );
  }

  Widget _title(BuildContext context, String t, [IconData? i, String? tip, VoidCallback? f]) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 34,
      child: Row(children: [
        const SizedBox(width: 8),
        Expanded(child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant))),
        if (i != null) IconButton(tooltip: tip, visualDensity: VisualDensity.compact, iconSize: 18, onPressed: f, icon: Icon(i)),
      ]),
    );
  }
}

/// Stands for "another device" where a drop asks for its destination.
final _nearby = ConnSpec(id: 'nearby', kind: ConnKind.peer);

/// Stands for the pinned folders in the same way.
final _pinHere = ConnSpec(id: 'pin', kind: ConnKind.peer);

/// Shows where to let go while a folder is being dragged, however far the
/// list is scrolled.
class _PinHere extends StatelessWidget {
  const _PinHere();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: inHand,
        builder: (context, d, _) {
          final c = Theme.of(context).colorScheme.primary;
          return AnimatedSize(
            duration: const Duration(milliseconds: 120),
            alignment: Alignment.topCenter,
            child: d == null || !pinnable(d)
                ? const SizedBox(width: double.infinity)
                : Container(
                    height: 52,
                    margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                        color: c.withValues(alpha: 0.12), border: Border.all(color: c, width: 1.5), borderRadius: BorderRadius.circular(8)),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.push_pin_outlined, size: 18, color: c),
                      const SizedBox(width: 8),
                      Flexible(
                          child: Text(tp('drop'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c))),
                    ]),
                  ),
          );
        },
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.label, required this.onTap, this.selected = false, this.trailing, this.onMiddle, this.drop, this.accept, this.onFiles});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onMiddle;
  final Widget? trailing;
  final (ConnSpec?, String)? Function()? drop;
  final bool Function(DragFiles)? accept;
  final Future<void> Function(DragFiles)? onFiles;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final w = Listener(
      onPointerDown: (e) {
        if (e.buttons == kMiddleMouseButton) onMiddle?.call();
      },
      child: Material(
        color: selected ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: touchUi ? 44 : 30),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                Icon(icon, size: 18, color: selected ? cs.primary : cs.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w600 : null))),
                ?trailing,
              ]),
            ),
          ),
        ),
      ),
    );
    return drop == null ? w : DropZone(radius: 7, target: drop!, accept: accept, onFiles: onFiles, child: w);
  }
}
