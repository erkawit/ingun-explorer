import 'package:material_ui/material_ui.dart';

import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'pane.dart';
import 'theme.dart';
import 'type_text.dart';

String typeLabel(String? t) => switch (t) {
      null => ty('all'),
      folderType => tr('folder'),
      '' => ty('none'),
      _ => t.toUpperCase(),
    };

/// Shows only one type of the files in a folder: a row of buttons, with the
/// types that do not fit in a menu, or just the menu where there is little room.
class TypeFilter extends StatelessWidget {
  const TypeFilter({super.key, required this.pane, required this.room});
  final Pane pane;

  /// Width of the whole path bar; the path keeps its share of it.
  final double room;

  static const _pad = 9.0, _gap = 4.0, _arrow = 18.0;
  static const _label = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500);

  /// Phones, and panes too narrow for buttons beside the path.
  bool get _menuOnly => touchUi || room < 640;

  @override
  Widget build(BuildContext context) {
    final total = pane.types.fold(0, (a, x) => a + x.$2);
    if (_menuOnly) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: room * 0.4),
          child: _menu(context, [(null, total), ...pane.types], typeLabel(pane.type), on: pane.type != null, icon: true),
        ),
      );
    }
    final scaler = MediaQuery.textScalerOf(context), style = DefaultTextStyle.of(context).style.merge(_label);
    double width(String label) {
      final t = TextPainter(text: TextSpan(text: label, style: style), textDirection: Directionality.of(context), textScaler: scaler, maxLines: 1)..layout();
      final w = t.width;
      t.dispose();
      // The border takes a pixel on each side, and one more covers rounding.
      return w.ceilToDouble() + 2 * _pad + _gap + 3;
    }

    String text((String?, int) x) => '${typeLabel(x.$1)} ${x.$2}';
    final all = <(String?, int)>[(null, total), ...pane.types];
    final limit = room * 0.6;
    final widths = [for (final x in all) width(text(x))];
    var fit = all.length;
    if (widths.fold(0.0, (a, w) => a + w) > limit) {
      // The menu is as wide as the longest label it can come to show.
      final menu = [ty('more'), for (final x in pane.types) typeLabel(x.$1)].map(width).reduce((a, b) => a > b ? a : b) + _arrow;
      var used = menu;
      fit = 0;
      while (fit < all.length && used + widths[fit] <= limit) {
        used += widths[fit++];
      }
    }
    final rest = all.sublist(fit);
    final hidden = rest.any((x) => x.$1 == pane.type);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final x in all.take(fit))
        Padding(
          padding: const EdgeInsets.only(left: _gap),
          child: _button(context, text(x), on: pane.type == x.$1, tap: () => pane.setType(x.$1)),
        ),
      if (rest.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(left: _gap),
          child: _menu(context, rest, hidden ? typeLabel(pane.type) : ty('more'), on: hidden),
        ),
      const SizedBox(width: _gap),
    ]);
  }

  Widget _button(BuildContext context, String label, {required bool on, VoidCallback? tap, bool arrow = false, bool icon = false}) {
    final cs = Theme.of(context).colorScheme;
    final color = on ? cs.primary : cs.onSurfaceVariant;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(7), side: BorderSide(color: on ? cs.primary.withValues(alpha: 0.6) : cs.outlineVariant));
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: _pad, vertical: touchUi ? 7 : 4),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon) Padding(padding: const EdgeInsets.only(right: 5), child: Icon(Icons.filter_list, size: 16, color: color)),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _label.copyWith(color: color))),
        if (arrow) Icon(Icons.arrow_drop_down, size: _arrow, color: color),
      ]),
    );
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        // The menu around it takes the tap when there is none here.
        child: tap == null ? body : InkWell(onTap: tap, child: body),
      ),
    );
  }

  Widget _menu(BuildContext context, List<(String?, int)> types, String label, {required bool on, bool icon = false}) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<VoidCallback>(
      tooltip: ty('filter'),
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
      onSelected: (f) => f(),
      itemBuilder: (context) => [
        for (final (t, n) in types)
          PopupMenuItem(
            value: () => pane.setType(t),
            height: touchUi ? 46 : 34,
            child: Row(children: [
              _icon(t, cs),
              const SizedBox(width: 12),
              Expanded(
                child: Text(typeLabel(t),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t == pane.type ? TextStyle(fontWeight: FontWeight.w600, color: cs.primary) : null),
              ),
              Text('$n', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
              const SizedBox(width: 8),
              SizedBox(width: 18, child: t == pane.type ? Icon(Icons.check, size: 18, color: cs.primary) : null),
            ]),
          ),
      ],
      child: _button(context, label, on: on, arrow: true, icon: icon),
    );
  }

  Widget _icon(String? t, ColorScheme cs) {
    if (t == null) return Icon(Icons.filter_list, size: 18, color: cs.onSurfaceVariant);
    final (i, c) = iconFor(Entry('', 'a.$t', t == folderType, 0, 0), cs);
    return Icon(i, size: 18, color: c);
  }
}
