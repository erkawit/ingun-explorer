import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state.dart';
import 'keys.dart';

/// The items a rectangle touches in a list with rows of a fixed height.
Iterable<int> rowsIn(Rect r, double rowHeight, int count) {
  final from = max(0, (r.top / rowHeight).floor()), to = min(count - 1, (r.bottom / rowHeight).floor());
  return [for (var i = from; i <= to; i++) i];
}

/// The same for a grid laid out with [grid] and [padding] around it.
Iterable<int> tilesIn(Rect r, SliverGridDelegateWithMaxCrossAxisExtent grid, double padding, double width, int count) {
  final room = width - padding * 2;
  final columns = max(1, (room / (grid.maxCrossAxisExtent + grid.crossAxisSpacing)).ceil());
  final stepX = (room + grid.crossAxisSpacing) / columns, stepY = grid.mainAxisExtent! + grid.mainAxisSpacing;
  final out = <int>[];
  final from = max(0, ((r.top - padding) / stepY).floor());
  for (var row = from; row * columns < count; row++) {
    if (padding + row * stepY > r.bottom) break;
    for (var c = 0; c < columns && row * columns + c < count; c++) {
      final tile = Rect.fromLTWH(padding + c * stepX, padding + row * stepY, stepX - grid.crossAxisSpacing, grid.mainAxisExtent!);
      if (tile.overlaps(r)) out.add(row * columns + c);
    }
  }
  return out;
}

/// Selects with the mouse: pressing on an empty place and pulling draws a
/// rectangle, and what it touches is selected. Ctrl, Command or Shift adds to
/// what was selected before.
class SelectionBand extends StatefulWidget {
  const SelectionBand({super.key, required this.pane, required this.hits, required this.child});
  final Pane pane;

  /// Items touched by a rectangle, measured from the start of the content.
  final Iterable<int> Function(Rect area, double width) hits;
  final Widget child;
  @override
  State<SelectionBand> createState() => _SelectionBandState();
}

class _SelectionBandState extends State<SelectionBand> {
  Offset? _from; // In the content, so that it stays put while scrolling.
  Offset _at = Offset.zero; // In the widget.
  Set<String> _before = const {};
  Timer? _scroller;

  Pane get _pane => widget.pane;
  double get _offset => _pane.scroll.hasClients ? _pane.scroll.offset : 0;
  Size get _size => (context.findRenderObject()! as RenderBox).size;

  /// The bar at the edge scrolls, it does not select.
  bool _allowed(Offset local) =>
      !(_pane.scroll.hasClients && _pane.scroll.position.maxScrollExtent > 0 && local.dx > _size.width - 14);

  void _start(DragStartDetails d) {
    _before = commandDown || HardwareKeyboard.instance.isShiftPressed ? {..._pane.selected} : const {};
    _from = d.localPosition + Offset(0, _offset);
    _at = d.localPosition;
    _select();
  }

  void _move(DragUpdateDetails d) {
    if (_from == null) return;
    _at = d.localPosition;
    _select();
    final beyond = _beyond();
    if (beyond == 0) {
      _scroller?.cancel();
      _scroller = null;
    } else {
      _scroller ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _scroll());
    }
  }

  /// How far the mouse is past the top (negative) or the bottom edge.
  double _beyond() {
    const edge = 18.0;
    final h = _size.height;
    if (_at.dy < edge) return _at.dy - edge;
    if (_at.dy > h - edge) return _at.dy - (h - edge);
    return 0;
  }

  void _scroll() {
    if (!mounted || _from == null || !_pane.scroll.hasClients) return _end();
    final s = _pane.scroll.position;
    final to = (s.pixels + (_beyond() * 0.3).clamp(-40.0, 40.0)).clamp(s.minScrollExtent, s.maxScrollExtent);
    if (to == s.pixels) return;
    _pane.scroll.jumpTo(to);
    _select();
  }

  void _select() {
    final area = Rect.fromPoints(_from!, _at + Offset(0, _offset));
    _pane.selectBand(widget.hits(area, _size.width), _before);
    setState(() {});
  }

  void _end() {
    _scroller?.cancel();
    _scroller = null;
    if (mounted && _from != null) setState(() => _from = null);
  }

  @override
  void dispose() {
    _scroller?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return RawGestureDetector(
      gestures: {
        _BandRecognizer: GestureRecognizerFactoryWithHandlers<_BandRecognizer>(
          _BandRecognizer.new,
          (r) => r
            ..allowed = _allowed
            ..dragStartBehavior = DragStartBehavior.down
            ..onStart = _start
            ..onUpdate = _move
            ..onEnd = ((_) => _end())
            ..onCancel = _end,
        ),
      },
      child: Stack(fit: StackFit.expand, children: [
        widget.child,
        if (_from != null)
          Positioned.fromRect(
            rect: Rect.fromPoints(_from! - Offset(0, _offset), _at),
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.7)),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _BandRecognizer extends PanGestureRecognizer {
  _BandRecognizer() : super(supportedDevices: {PointerDeviceKind.mouse});
  bool Function(Offset local) allowed = (_) => true;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      event.buttons == kPrimaryButton && allowed(event.localPosition) && super.isPointerAllowed(event);
}
