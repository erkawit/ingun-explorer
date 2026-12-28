import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/linux/system.dart';
import '../core/local_fs.dart';
import '../core/native.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'dialogs.dart';

/// Files being dragged inside the app.
class DragFiles {
  DragFiles(List<Entry> e, this.conn) : _read = (() => e);

  /// Reads the selection when first needed: grabbing an unselected row
  /// selects it only as the drag begins.
  DragFiles.lazy(this._read, this.conn);
  final List<Entry> Function() _read;
  late final List<Entry> entries = _read();
  final ConnSpec? conn;
}

/// What is being dragged inside the app now.
final inHand = ValueNotifier<DragFiles?>(null);

/// Whether dropping these on the sidebar pins them: folders and nothing else.
bool pinnable(DragFiles d) => d.entries.isNotEmpty && d.entries.every((e) => e.isDir) && app.canPin(d.conn);

/// A place files can be dropped on, both from inside the app and from other
/// programs. Zones may nest (a folder row inside a pane); the innermost wins.
class DropZone extends StatefulWidget {
  const DropZone({super.key, required this.target, required this.child, this.radius = 0, this.accept, this.onFiles});

  /// Destination folder; null while nothing can be dropped here.
  final (ConnSpec?, String)? Function() target;
  final Widget child;
  final double radius;
  final bool Function(DragFiles)? accept;

  /// Takes the files instead of copying them to [target].
  final Future<void> Function(DragFiles)? onFiles;
  @override
  State<DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<DropZone> {
  static final _all = <_DropZoneState>{};
  static _DropZoneState? _hot;
  bool _native = false;

  /// The innermost zone here, leaving out those that refuse [d].
  static _DropZoneState? _at(Offset pos, [DragFiles? d]) {
    _DropZoneState? best;
    var area = double.infinity;
    for (final z in _all) {
      final b = z.context.findRenderObject() as RenderBox?;
      if (b == null || !b.attached || !b.hasSize || z.widget.target() == null) continue;
      if (d != null && z.widget.accept?.call(d) == false) continue;
      if (!TickerMode.valuesOf(z.context).enabled) continue;
      final r = b.localToGlobal(Offset.zero) & b.size;
      if (r.contains(pos) && r.width * r.height < area) {
        best = z;
        area = r.width * r.height;
      }
    }
    return best;
  }

  static void _heat(_DropZoneState? z) {
    if (_hot == z) return;
    final old = _hot;
    _hot = z;
    if (old != null && old.mounted) old.setState(() => old._native = false);
    z?.setState(() => z._native = true);
  }

  @override
  void initState() {
    super.initState();
    _all.add(this);
  }

  @override
  void dispose() {
    _all.remove(this);
    if (_hot == this) _hot = null;
    super.dispose();
  }

  bool _ok(DragFiles d) {
    final t = widget.target();
    if (t == null || (widget.accept != null && !widget.accept!(d))) return false;
    if (d.entries.isEmpty) return false;
    final same = d.conn?.id == t.$1?.id;
    // Dropping something where it already is, or into itself, is a slip.
    return !same || !d.entries.any((e) => e.path == t.$2 || app.vfs(d.conn).parent(e.path) == t.$2);
  }

  @override
  Widget build(BuildContext context) => DragTarget<DragFiles>(
        onWillAcceptWithDetails: (d) => _ok(d.data),
        onAcceptWithDetails: (d) {
          final t = widget.target();
          final take = widget.onFiles;
          if (take != null) {
            unawaited(take(d.data));
          } else if (t != null) {
            unawaited(dropFiles(context, d.data, t.$1, t.$2));
          }
        },
        builder: (context, hot, _) {
          final on = hot.isNotEmpty || _native;
          final c = Theme.of(context).colorScheme.primary;
          return DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color: on ? c.withValues(alpha: 0.10) : null,
              border: on ? Border.all(color: c, width: 1.5) : null,
              borderRadius: BorderRadius.circular(widget.radius),
            ),
            child: widget.child,
          );
        },
      );
}

/// Copies or moves after a drop. On PC it follows the Windows rules (same
/// drive moves, other places copy; Ctrl copies, Shift moves) with a Mac's own
/// keys there; on a phone,
/// which has no such keys, it asks.
Future<void> dropFiles(BuildContext context, DragFiles d, ConnSpec? to, String dir, {bool? move}) async {
  if (Platform.isAndroid) {
    move = await showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(tr('items', ['${d.entries.length}'])),
        children: [
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, false),
              child: ListTile(leading: const Icon(Icons.copy), title: Text(tr('copyHere')))),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(c, true),
              child: ListTile(leading: const Icon(Icons.drive_file_move_outlined), title: Text(tr('moveHere')))),
        ],
      ),
    );
    if (move == null || !context.mounted) return;
  } else {
    final k = HardwareKeyboard.instance;
    // A Mac copies with Option and moves with Command.
    final mac = Platform.isMacOS;
    move ??= (mac ? k.isMetaPressed : k.isShiftPressed) ||
        (!(mac ? k.isAltPressed : k.isControlPressed) &&
            d.conn?.id == to?.id &&
            (d.conn != null || _drive(d.entries.first.path) == _drive(dir)));
  }
  await sendFiles(context, d.entries, d.conn, to, dir, move: move);
}

String _drive(String path) {
  if (Platform.isLinux) return Mount.of(path).path;
  if (!Platform.isMacOS) return p.rootPrefix(path).toLowerCase();
  final s = p.split(path);
  return s.length > 2 && s[1] == 'Volumes' ? s[2] : '';
}

/// Receives drops from other programs and hands them to the zone below.
class NativeDrops extends StatefulWidget {
  const NativeDrops({super.key, required this.child});
  final Widget child;
  @override
  State<NativeDrops> createState() => _NativeDropsState();
}

class _NativeDropsState extends State<NativeDrops> {
  StreamSubscription<DropEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = Native.drops.listen(_on);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _on(DropEvent e) async {
    if (e.kind == 'leave') return _DropZoneState._heat(null);
    final pos = e.pos / MediaQuery.devicePixelRatioOf(context);
    var z = _DropZoneState._at(pos);
    if (e.kind == 'over') return _DropZoneState._heat(z);
    _DropZoneState._heat(null);
    final t = z?.widget.target();
    if (t == null) return;
    var paths = e.paths;
    if (paths.isEmpty && e.token != null) {
      // Content from another Android app: save it, then send it on if the
      // target is a server.
      final dir = t.$1 == null ? t.$2 : Directory(p.join(app.dataDir, 'drop${e.token}')).path;
      await Directory(dir).create(recursive: true);
      paths = await Native.saveDrop(e.token!, dir);
      if (t.$1 == null) {
        app.refreshWhere(null, {dir});
        return;
      }
      final items = [for (final x in paths) ?await LocalVfs().stat(x)];
      final take = z?.widget.onFiles;
      if (items.isNotEmpty && take != null) {
        await take(DragFiles(items, null));
        await Directory(dir).delete(recursive: true);
        return;
      }
      if (items.isNotEmpty) await app.transfer(items, null, t.$1, t.$2, move: true, record: false);
      return;
    }
    final items = [for (final x in paths) ?await LocalVfs().stat(x)];
    final d = DragFiles(items, null);
    z = _DropZoneState._at(pos, d);
    if (items.isEmpty || z == null || !z._ok(d) || !mounted) return;
    final take = z.widget.onFiles;
    if (take != null) return take(d);
    final to = z.widget.target();
    if (to != null) await dropFiles(context, d, to.$1, to.$2, move: e.move);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Makes a row draggable. Leaving the window (PC) or being in split screen
/// (Android) turns the drag into a system one, so other programs can take it.
class FileDrag extends StatefulWidget {
  const FileDrag({super.key, required this.files, required this.child, this.onStart, this.grabs});
  final DragFiles Function() files;

  /// Whether a press at this place may start a drag; everywhere if null.
  final bool Function(Offset global)? grabs;
  final VoidCallback? onStart;
  final Widget child;
  @override
  State<FileDrag> createState() => _FileDragState();
}

class _FileDragState extends State<FileDrag> {
  bool _handed = false;

  static void _over() => inHand.value = null;

  void _system() {
    if (_handed) return;
    final f = widget.files();
    if (f.conn != null) return;
    _handed = true;
    _over();
    unawaited(Native.startDrag([for (final e in f.entries) e.path]));
  }

  @override
  Widget build(BuildContext context) {
    final feedback = Builder(builder: (_) {
      final f = widget.files();
      return Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(f.entries.length == 1 ? f.entries.first.name : tr('items', ['${f.entries.length}'])),
        ),
      );
    });
    if (Platform.isAndroid) {
      return LongPressDraggable<DragFiles>(
        data: widget.files(),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: feedback,
        onDragStarted: () async {
          widget.onStart?.call();
          inHand.value = widget.files();
          _handed = false;
          if (await Native.inSplitScreen()) _system();
        },
        // Unlike onDragEnd, these come even when the row has scrolled away.
        onDragCompleted: _over,
        onDraggableCanceled: (_, _) => _over(),
        child: widget.child,
      );
    }
    return _MouseDrag(
      grabs: (at) => widget.grabs?.call(at) ?? true,
      data: widget.files(),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: feedback,
      onDragStarted: () {
        _handed = false;
        widget.onStart?.call();
        inHand.value = widget.files();
      },
      onDragCompleted: _over,
      onDraggableCanceled: (_, _) => _over(),
      onDragUpdate: (d) {
        final s = MediaQuery.sizeOf(context);
        final o = d.globalPosition;
        if (o.dx < 0 || o.dy < 0 || o.dx >= s.width || o.dy >= s.height) _system();
      },
      child: widget.child,
    );
  }
}

class _MouseDrag extends Draggable<DragFiles> {
  const _MouseDrag({
    required this.grabs,
    required super.data,
    required super.feedback,
    required super.child,
    super.dragAnchorStrategy,
    super.onDragStarted,
    super.onDragCompleted,
    super.onDraggableCanceled,
    super.onDragUpdate,
  });
  final bool Function(Offset global) grabs;

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) => _GrabRecognizer(grabs)..onStart = onStart;
}

class _GrabRecognizer extends ImmediateMultiDragGestureRecognizer {
  _GrabRecognizer(this.grabs);
  final bool Function(Offset global) grabs;

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && grabs(event.position);
}
