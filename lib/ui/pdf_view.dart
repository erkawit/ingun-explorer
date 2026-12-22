import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/native.dart';

/// All pages of a PDF, drawn by the system as they scroll into view.
class PdfView extends StatefulWidget {
  const PdfView({super.key, required this.path, required this.pages});
  final String path;

  /// Width and height of each page, in points.
  final List<Size> pages;
  @override
  State<PdfView> createState() => _PdfViewState();
}

class _PdfViewState extends State<PdfView> {
  final _y = ScrollController(), _x = ScrollController();
  double _zoom = 1;
  int _page = 0;
  List<double> _tops = [];

  @override
  void initState() {
    super.initState();
    _y.addListener(_where);
  }

  @override
  void didUpdateWidget(PdfView old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      _zoom = 1;
      if (_y.hasClients) _y.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _y.dispose();
    _x.dispose();
    super.dispose();
  }

  void _where() {
    final middle = _y.offset + _y.position.viewportDimension / 2;
    final i = max(0, _tops.lastIndexWhere((t) => t <= middle));
    if (i != _page) setState(() => _page = i);
  }

  void _setZoom(double z) {
    final next = z.clamp(1.0, 5.0), k = next / _zoom;
    if (k == 1) return;
    final at = _y.hasClients ? _y.offset : 0.0;
    setState(() => _zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_y.hasClients) _y.jumpTo((at * k).clamp(0, _y.position.maxScrollExtent));
      if (_x.hasClients) _x.jumpTo(_x.position.maxScrollExtent / 2);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      const gap = 10.0;
      final width = max(40.0, min(box.maxWidth - 2 * gap, 900.0)) * _zoom;
      final heights = [for (final s in widget.pages) width * s.height / s.width];
      var y = gap;
      _tops = [
        for (final h in heights) () {
              final t = y;
              y += h + gap;
              return t;
            }()
      ];
      // A little sharper than the screen needs, and in steps, so that dragging
      // the divider does not redraw every page all the time.
      final px = min(((width * MediaQuery.devicePixelRatioOf(context)) / 300).ceil() * 300, 3600);
      final list = ListView.builder(
        controller: _y,
        padding: const EdgeInsets.only(top: gap),
        itemCount: widget.pages.length,
        itemExtentBuilder: (i, _) => i < heights.length ? heights[i] + gap : null,
        itemBuilder: (_, i) => Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: width,
            height: heights[i],
            decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 1))]),
            child: _Page(path: widget.path, index: i, width: px),
          ),
        ),
      );
      final wide = max(box.maxWidth, width + 2 * gap);
      return ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Stack(children: [
          if (wide > box.maxWidth)
            Scrollbar(controller: _x, child: SingleChildScrollView(controller: _x, scrollDirection: Axis.horizontal, child: SizedBox(width: wide, child: list)))
          else
            list,
          Positioned(
            left: 0,
            right: 0,
            bottom: 10,
            child: Center(
              child: Material(
                color: cs.inverseSurface.withValues(alpha: 0.86),
                borderRadius: BorderRadius.circular(20),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _button(Icons.remove, _zoom > 1 ? () => _setZoom(_zoom / 1.25) : null),
                  Text('${min(_page + 1, widget.pages.length)} / ${widget.pages.length}', style: TextStyle(fontSize: 12.5, color: cs.onInverseSurface)),
                  _button(Icons.add, _zoom < 5 ? () => _setZoom(_zoom * 1.25) : null),
                ]),
              ),
            ),
          ),
        ]),
      );
    });
  }

  Widget _button(IconData i, VoidCallback? f) => IconButton(
      onPressed: f, iconSize: 18, visualDensity: VisualDensity.compact, color: Theme.of(context).colorScheme.onInverseSurface, disabledColor: Theme.of(context).colorScheme.onInverseSurface.withValues(alpha: 0.35), icon: Icon(i));
}

class _Page extends StatefulWidget {
  const _Page({required this.path, required this.index, required this.width});
  final String path;
  final int index, width;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  Uint8List? _bytes;
  int _asked = 0;

  /// Pages that fast scrolling only passes are not worth drawing.
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _wait = Timer(const Duration(milliseconds: 80), _draw);
  }

  @override
  void didUpdateWidget(_Page old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.index != widget.index) _bytes = null;
    if (old.path != widget.path || old.index != widget.index || old.width != widget.width) {
      _wait?.cancel();
      _wait = Timer(const Duration(milliseconds: 150), _draw);
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Future<void> _draw() async {
    final n = ++_asked;
    final b = await Native.pdfPage(widget.path, widget.index, widget.width);
    if (mounted && n == _asked && b != null) setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) =>
      _bytes == null ? const SizedBox() : Image.memory(_bytes!, fit: BoxFit.fill, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox());
}
