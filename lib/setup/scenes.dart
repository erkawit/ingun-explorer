import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'text.dart';

/// Small moving pictures of what the app does, drawn with its own colors so
/// they follow the language and the light or dark theme. [t] runs from 0 to 1.
class Scene extends StatelessWidget {
  const Scene(this.index, this.t, {super.key});
  final int index;
  final double t;

  @override
  Widget build(BuildContext context) => switch (index) {
        0 => _Panes(t),
        1 => _Search(t),
        2 => _Preview(t),
        _ => _Send(t),
      };
}

/// How far [t] is between [a] and [b], eased.
double _part(double t, double a, double b) => Curves.easeInOutCubic.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

const _folder = (Icons.folder_rounded, Color(0xFFE5A93C));
const _photo = (Icons.image_outlined, Color(0xFF3B9E6E));
const _pdf = (Icons.picture_as_pdf_outlined, Color(0xFFD64545));
const _doc = (Icons.article_outlined, Color(0xFF3F7FD1));
const _film = (Icons.movie_outlined, Color(0xFFB45BC4));

class _File extends StatelessWidget {
  const _File(this.icon, this.name, {this.on = 0, this.info});
  final (IconData, Color) icon;
  final String name;
  final double on;
  final String? info;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 34,
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.16 * on), borderRadius: BorderRadius.circular(6)),
      child: Row(children: [
        Icon(icon.$1, color: icon.$2, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
        if (info != null) Text(info!, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child, this.active = false});
  final Widget child;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: active ? cs.primary : cs.outlineVariant),
      ),
      child: child,
    );
  }
}

class _Panes extends StatelessWidget {
  const _Panes(this.t);
  final double t;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final picked = _part(t, 0.08, 0.16), go = _part(t, 0.24, 0.52), landed = _part(t, 0.50, 0.58);
    final trip = st('demoTrip');
    return LayoutBuilder(builder: (context, box) {
      final half = (box.maxWidth - 8) / 2;
      return Stack(clipBehavior: Clip.none, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              child: _Box(
                  active: landed < 0.5,
                  child: Column(children: [
                    _File(_folder, trip),
                    _File(_photo, '${st('demoBeach')} 1.jpg', on: picked),
                    _File(_photo, '${st('demoBeach')} 2.jpg', on: picked),
                    _File(_photo, '${st('demoBeach')} 3.jpg', on: picked),
                    _File(_film, '$trip.mp4'),
                  ]))),
          const SizedBox(width: 8),
          Expanded(
              child: _Box(
                  active: landed >= 0.5,
                  child: Column(children: [
                    _File(_doc, '${st('demoPlan')}.docx'),
                    _File(_pdf, '${st('demoBudget')}.pdf'),
                    for (var i = 1; i <= 3; i++) Opacity(opacity: landed, child: _File(_photo, '${st('demoBeach')} $i.jpg', on: landed)),
                  ]))),
        ]),
        if (picked == 1 && landed < 1)
          Positioned(
            left: half * 0.28 + go * (half + 8),
            top: 74 + 24 * go - 26 * sin(pi * go),
            child: Opacity(
              opacity: 1 - landed,
              child: Transform.rotate(
                angle: -0.05 * sin(pi * go),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 6))],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.image_outlined, size: 18, color: cs.onPrimary),
                    const SizedBox(width: 8),
                    Text('3', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cs.onPrimary)),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class _Search extends StatelessWidget {
  const _Search(this.t);
  final double t;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final word = st('demoTrip').characters;
    final typed = word.take((_part(t, 0.10, 0.42) * word.length).round()).toString();
    final all = [
      (_folder, '${st('demoTrip')} 2026', ''),
      (_doc, '${st('demoPlan')}.docx', '184 KB'),
      (_film, '${st('demoTrip')} ${st('demoBeach')}.mp4', '812 MB'),
      (_pdf, '${st('demoBudget')} ${st('demoTrip')}.pdf', '1.2 MB'),
      (_photo, '${st('demoBeach')}.jpg', '3.4 MB'),
    ];
    return Column(children: [
      Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: cs.primary, width: 1.5)),
        child: Row(children: [
          Icon(Icons.search, size: 20, color: cs.primary),
          const SizedBox(width: 10),
          Text(typed, style: const TextStyle(fontSize: 15)),
          if ((t * 12).floor().isEven || typed.length < word.string.length) Container(width: 1.5, height: 18, margin: const EdgeInsets.only(left: 1), color: cs.primary),
        ]),
      ),
      const SizedBox(height: 8),
      Expanded(
        child: _Box(
          child: Column(children: [
            for (final (icon, name, info) in all)
              _Shrink(
                shown: typed.isEmpty || name.contains(typed) ? 1 : 0,
                child: _File(icon, name, info: info, on: typed.isNotEmpty && name.startsWith(typed) && icon == _folder ? 1 : 0),
              ),
          ]),
        ),
      ),
    ]);
  }
}

class _Shrink extends StatelessWidget {
  const _Shrink({required this.shown, required this.child});
  final double shown;
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: shown),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: child,
        builder: (_, v, child) => ClipRect(child: Align(heightFactor: v, child: Opacity(opacity: v, child: child))),
      );
}

class _Preview extends StatelessWidget {
  const _Preview(this.t);
  final double t;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final at = min(2, (t * 3).floor());
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        flex: 5,
        child: _Box(
          active: true,
          child: Column(children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: cs.primary.withValues(alpha: i == at ? 0.16 : 0), borderRadius: BorderRadius.circular(6)),
                  child: Row(children: [
                    AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(4), child: CustomPaint(painter: _View(i)))),
                    const SizedBox(width: 8),
                    Expanded(child: Text('${st('demoBeach')} ${i + 1}.jpg', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
                  ]),
                ),
              ),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 6,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            child: SizedBox.expand(key: ValueKey(at), child: CustomPaint(painter: _View(at))),
          ),
        ),
      ),
    ]);
  }
}

/// Three seaside views: noon, sunset, and night.
class _View extends CustomPainter {
  const _View(this.i);
  final int i;
  @override
  void paint(Canvas c, Size s) {
    final (sky, sun, far, sea, sand) = const [
      (Color(0xFFBFE6F2), Color(0xFFFFF3C4), Color(0xFF6FA98C), Color(0xFF3FA7B8), Color(0xFFF0DDB2)),
      (Color(0xFFF7B27A), Color(0xFFFFE3A0), Color(0xFF8A5A6B), Color(0xFFC96F5A), Color(0xFF6B4552)),
      (Color(0xFF16283F), Color(0xFFF3F1E2), Color(0xFF0E1C2D), Color(0xFF1F4460), Color(0xFF2B3A48)),
    ][i];
    final w = s.width, h = s.height;
    final f = Paint()..color = sky;
    c.drawRect(Offset.zero & s, f);
    c.drawCircle(Offset(w * (i == 1 ? 0.55 : 0.74), h * (i == 1 ? 0.50 : 0.24)), h * 0.10, f..color = sun);
    c.drawPath(
        Path()
          ..moveTo(0, h * 0.58)
          ..quadraticBezierTo(w * 0.16, h * (0.30 + i * 0.05), w * 0.36, h * 0.50)
          ..quadraticBezierTo(w * 0.46, h * 0.42, w * 0.62, h * 0.58)
          ..close(),
        f..color = far);
    c.drawRect(Rect.fromLTRB(0, h * 0.57, w, h), f..color = sea);
    c.drawPath(
        Path()
          ..moveTo(0, h * 0.86)
          ..quadraticBezierTo(w * 0.4, h * 0.72, w, h * 0.88)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        f..color = sand);
    // A small sailing boat.
    final x = w * 0.70, y = h * 0.66, k = h * 0.09;
    c.drawPath(Path()..moveTo(x, y - k * 1.6)..lineTo(x + k, y - k * 0.2)..lineTo(x, y - k * 0.2)..close(), f..color = sun);
    c.drawPath(Path()..moveTo(x - k * 0.8, y)..lineTo(x + k * 1.2, y)..lineTo(x + k * 0.8, y + k * 0.45)..lineTo(x - k * 0.4, y + k * 0.45)..close(), f..color = sun);
  }

  @override
  bool shouldRepaint(_View old) => old.i != i;
}

class _Send extends StatelessWidget {
  const _Send(this.t);
  final double t;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget machine(IconData i) => Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle, border: Border.all(color: cs.outlineVariant)),
          child: Icon(i, size: 30, color: cs.primary),
        );
    final files = [(_film, '${st('demoTrip')}.mp4', 0.06, 0.78), (_photo, '${st('demoBeach')}.jpg', 0.10, 0.40), (_pdf, '${st('demoPlan')}.pdf', 0.30, 0.62)];
    return Column(children: [
      SizedBox(
        height: 92,
        child: Row(children: [
          const SizedBox(width: 24),
          machine(Icons.laptop_mac_outlined),
          Expanded(
            child: LayoutBuilder(
              builder: (_, box) => Stack(alignment: Alignment.centerLeft, children: [
                const SizedBox(height: 10, width: double.infinity),
                Container(height: 2, color: cs.outlineVariant),
                for (var i = 0; i < 3; i++)
                  if (t < 0.80)
                    Positioned(
                      left: ((t * 3 + i / 3) % 1) * (box.maxWidth - 10),
                      child: Container(width: 10, height: 10, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle)),
                    ),
              ]),
            ),
          ),
          machine(Icons.dns_outlined),
          const SizedBox(width: 24),
        ]),
      ),
      Expanded(
        child: _Box(
          child: Column(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final (icon, name, a, b) in files)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(children: [
                  Icon(icon.$1, color: icon.$2, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 4),
                      ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(value: ((t - a) / (b - a)).clamp(0, 1), minHeight: 4, backgroundColor: cs.surfaceContainerHighest)),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Icon(Icons.check_circle, size: 18, color: cs.primary.withValues(alpha: _part(t, b, b + 0.04))),
                ]),
              ),
          ]),
        ),
      ),
    ]);
  }
}
