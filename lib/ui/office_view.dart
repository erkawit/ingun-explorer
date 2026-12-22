import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/office.dart';
import '../i18n.dart';

const _ink = Color(0xFF1B1F1F);
Color _rgb(int c) => Color(0xFF000000 | c);

/// Draws a document from its content, on white paper in both themes.
class OfficeView extends StatelessWidget {
  const OfficeView({super.key, required this.office});
  final Office office;

  @override
  Widget build(BuildContext context) => switch (office) {
        final TextDocument d => _Text(d),
        final Workbook b => _Book(b),
        final Deck d => _Slides(d),
      };
}

TextAlign _align(ParaAlign a) => switch (a) { ParaAlign.start => TextAlign.start, ParaAlign.center => TextAlign.center, ParaAlign.end => TextAlign.end, ParaAlign.justify => TextAlign.justify };

/// One paragraph. [scale] turns points into pixels.
class _Para extends StatelessWidget {
  const _Para(this.p, {required this.scale, this.usual = 11, this.back = Colors.white, this.gap = 4});
  final Para p;
  final double scale, usual, gap;
  final Color back;

  @override
  Widget build(BuildContext context) {
    final head = p.heading == 0 ? 0.0 : const [17.0, 14.5, 13.0, 12.0][min(p.heading, 4) - 1];
    TextStyle style(Run r) {
      var c = r.color == null ? _ink : _rgb(r.color!);
      // A colour meant for a background that is not drawn here.
      final dark = back.computeLuminance() < 0.35;
      if (r.color == null && dark) c = Colors.white;
      if ((c.computeLuminance() - back.computeLuminance()).abs() < 0.12) c = dark ? Colors.white : _ink;
      final size = (r.size ?? (head > 0 ? head : usual)) * scale;
      return TextStyle(
          fontSize: max(1, r.raised == 0 ? size : size * 0.7),
          fontWeight: r.bold || head > 0 ? FontWeight.w700 : FontWeight.w400,
          fontStyle: r.italic ? FontStyle.italic : null,
          decoration: TextDecoration.combine([if (r.underline) TextDecoration.underline, if (r.strike) TextDecoration.lineThrough]),
          decorationColor: c,
          color: c,
          fontFeatures: [if (r.raised > 0) const FontFeature.superscripts() else if (r.raised < 0) const FontFeature.subscripts()],
          height: 1.35);
    }

    final first = p.runs.firstOrNull;
    final base = first == null ? TextStyle(fontSize: usual * scale, color: _ink, height: 1.35) : style(first);
    final text = Text.rich(TextSpan(style: base, children: [if (p.runs.isEmpty) const TextSpan(text: ' '), for (final r in p.runs) TextSpan(text: r.text, style: style(r))]),
        textAlign: _align(p.align), textScaler: TextScaler.noScaling);
    final indent = min(p.indent, 160.0) * scale;
    final hang = 18 * scale;
    return Padding(
      padding: EdgeInsets.only(left: p.bullet.isEmpty ? indent : max(0, indent - hang), top: head > 0 ? 6 * scale : 0, bottom: gap * scale),
      child: p.bullet.isEmpty
          ? text
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: hang),
                child: Padding(padding: EdgeInsets.only(right: 4 * scale), child: Text(p.bullet, style: base.copyWith(decoration: TextDecoration.none), textScaler: TextScaler.noScaling)),
              ),
              Expanded(child: text),
            ]),
    );
  }
}

class _Text extends StatelessWidget {
  const _Text(this.d);
  final TextDocument d;

  static Widget _block(Block b, double scale) => switch (b) {
        final Para p => _Para(p, scale: scale),
        final Picture p => Padding(
            padding: EdgeInsets.symmetric(vertical: 4 * scale),
            child: Align(
                child: Image.memory(p.bytes, width: p.width == null ? null : p.width! * scale, fit: BoxFit.contain, cacheWidth: 1200, errorBuilder: (_, _, _) => const SizedBox())),
          ),
        final Grid g => _grid(g, scale),
      };

  static Widget _grid(Grid g, double scale) {
    final columns = g.rows.fold(1, (a, r) => max(a, r.fold(0, (n, c) => n + c.span)));
    final widths = [for (var i = 0; i < columns; i++) i < g.widths.length ? g.widths[i] : (g.widths.isEmpty ? 1.0 : g.widths.last)];
    const line = BorderSide(color: Color(0xFFB9C2C2), width: 0.8);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5 * scale),
      child: DecoratedBox(
        decoration: const BoxDecoration(border: Border(top: line, left: line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final r in g.rows)
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: () {
                var at = 0;
                final out = <Widget>[];
                for (final c in r) {
                  final wide = widths.skip(at).take(c.span).fold(0.0, (a, b) => a + b);
                  at += c.span;
                  out.add(Expanded(
                    flex: max(1, (wide / widths.fold(0.0, (a, b) => a + b) * 10000).round()),
                    child: Container(
                      decoration: BoxDecoration(color: c.color == null ? null : _rgb(c.color!), border: const Border(right: line, bottom: line)),
                      padding: EdgeInsets.symmetric(horizontal: 4 * scale, vertical: 2 * scale),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final b in c.blocks)
                          b is Para ? _Para(b, scale: scale, gap: 0, back: c.color == null ? Colors.white : _rgb(c.color!)) : _block(b, scale),
                      ]),
                    ),
                  ));
                }
                return out;
              }()),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // Paper in a wide window; in a narrow pane the text simply fills it.
        final wide = box.maxWidth > 620;
        final width = wide ? min(box.maxWidth - 32, 860.0) : box.maxWidth;
        final scale = wide ? width / 595 : 1.2;
        final side = wide ? 56 * scale : 14.0;
        return ColoredBox(
          color: wide ? Theme.of(context).colorScheme.surfaceContainerHighest : Colors.white,
          child: Center(
            child: Container(
              width: width,
              color: Colors.white,
              child: SelectionArea(
                child: ListView.builder(
                  padding: EdgeInsets.symmetric(horizontal: side, vertical: wide ? 40 : 14),
                  itemCount: d.blocks.length + (d.cut ? 1 : 0),
                  itemBuilder: (_, i) => i == d.blocks.length ? const Text('…', style: TextStyle(color: _ink)) : _block(d.blocks[i], scale),
                ),
              ),
            ),
          ),
        );
      });
}

class _Book extends StatefulWidget {
  const _Book(this.b);
  final Workbook b;
  @override
  State<_Book> createState() => _BookState();
}

class _BookState extends State<_Book> {
  int _at = 0;
  final _x = ScrollController(), _y = ScrollController();

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  static String _letter(int i) => i < 26 ? String.fromCharCode(65 + i) : '${_letter(i ~/ 26 - 1)}${_letter(i % 26)}';
  static final _number = RegExp(r'^-?[\d,]+(\.\d+)?%?$');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sheets = widget.b.sheets;
    if (sheets.isEmpty) return const SizedBox();
    final s = sheets[_at.clamp(0, sheets.length - 1)];
    final columns = s.rows.fold(1, (a, r) => max(a, r.length));
    final widths = [
      for (var i = 0; i < columns; i++)
        (s.rows.take(200).fold(3, (a, r) => max(a, i < r.length ? r[i].split('\n').fold(0, (m, l) => max(m, l.length)) : 0)) * 7.6 + 18).clamp(48.0, 280.0)
    ];
    const edge = BorderSide(color: Color(0xFFDDE3E3), width: 0.8);
    const cellBorder = Border(right: edge, bottom: edge);
    Widget cell(String t, double w, {bool head = false}) => Container(
          width: w,
          height: 28,
          alignment: head ? Alignment.center : (_number.hasMatch(t) ? Alignment.centerRight : Alignment.centerLeft),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(color: head ? const Color(0xFFEFF3F3) : Colors.white, border: cellBorder),
          child: Text(t.replaceAll('\n', ' '),
              maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 13, color: head ? const Color(0xFF5D6B6B) : _ink)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (sheets.length > 1)
        SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(6), children: [
            for (final (i, x) in sheets.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: Text(x.name, style: const TextStyle(fontSize: 12.5)), selected: i == _at, showCheckmark: false, onSelected: (_) => setState(() => _at = i)),
              ),
          ]),
        ),
      Expanded(
        child: s.rows.isEmpty
            ? Center(child: Text(tr('emptySheet'), style: TextStyle(color: cs.onSurfaceVariant)))
            : ColoredBox(
                color: Colors.white,
                child: Scrollbar(
                  controller: _x,
                  child: SingleChildScrollView(
                    controller: _x,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: 44 + widths.fold(0.0, (a, b) => a + b),
                      child: Column(children: [
                        Row(children: [cell('', 44, head: true), for (var i = 0; i < columns; i++) cell(_letter(i), widths[i], head: true)]),
                        Expanded(
                          child: ListView.builder(
                            controller: _y,
                            itemExtent: 28,
                            itemCount: s.rows.length + (s.cut ? 1 : 0),
                            itemBuilder: (_, r) => r == s.rows.length
                                ? cell('…', 44, head: true)
                                : Row(children: [cell('${r + 1}', 44, head: true), for (var i = 0; i < columns; i++) cell(i < s.rows[r].length ? s.rows[r][i] : '', widths[i])]),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }
}

class _Slides extends StatelessWidget {
  const _Slides(this.d);
  final Deck d;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = min(box.maxWidth - 20, 980.0), height = width * d.height / d.width, scale = width / d.width;
        return ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 10),
            itemCount: d.slides.length,
            itemBuilder: (_, i) {
              final s = d.slides[i], back = s.back == null ? Colors.white : _rgb(s.back!);
              return Center(
                child: Container(
                  width: width,
                  height: height,
                  margin: const EdgeInsets.only(bottom: 12),
                  clipBehavior: Clip.hardEdge,
                  decoration: BoxDecoration(color: back, boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 1))]),
                  child: Stack(children: [
                    for (final x in s.items) _item(x, width, height, scale, back),
                    Positioned(right: 6, bottom: 4, child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: Color(0xFF8A9696)))),
                  ]),
                ),
              );
            },
          ),
        );
      });

  static Widget _item(SlideItem x, double w, double h, double scale, Color back) {
    final under = x.fill == null ? back : _rgb(x.fill!);
    return Positioned(
      left: x.x * w,
      top: x.y * h,
      width: max(1, x.w * w),
      height: max(1, x.h * h),
      child: x.picture != null
          ? Image.memory(x.picture!, fit: BoxFit.fill, cacheWidth: 1200, errorBuilder: (_, _, _) => const SizedBox())
          : Container(
              color: x.fill == null ? null : under,
              alignment: x.middle ? Alignment.center : Alignment.topCenter,
              padding: EdgeInsets.symmetric(horizontal: 7 * scale, vertical: 3.6 * scale),
              child: x.paras.isEmpty
                  ? null
                  // Other fonts run wider than the ones the slide was made with.
                  : LayoutBuilder(
                      builder: (_, b) => FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: x.middle ? Alignment.center : Alignment.topCenter,
                            child: SizedBox(
                              width: b.maxWidth,
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                                for (final p in x.paras) _Para(p, scale: scale, usual: 18, back: under, gap: 2),
                              ]),
                            ),
                          )),
            ),
    );
  }
}
