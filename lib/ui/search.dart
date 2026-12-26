import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide showSearch;
import 'package:path/path.dart' as p;

import '../core/apps.dart';
import '../core/local_fs.dart';
import '../core/native.dart';
import '../core/natural.dart';
import '../core/search.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'keys.dart';

import 'pane.dart';
import 'search_text.dart';
import 'theme.dart';

/// Search over the names of all files; results follow each keystroke.
Future<void> showSearch(BuildContext context) {
  app.search.refresh();
  return showDialog<void>(context: context, builder: (_) => const SearchBox());
}

/// Kinds of files offered as buttons, and their extensions.
const searchKinds = <String, Set<String>>{
  'documents': {...docExt, 'pdf', 'txt', 'md', 'pages', 'numbers', 'key', 'epub'},
  'pictures': {...imageExt, 'svg', 'tif', 'tiff', 'psd', 'ai', 'raw', 'cr2', 'cr3', 'nef', 'arw', 'dng'},
  'videos': {'mp4', 'mkv', 'mov', 'avi', 'webm', 'm4v', '3gp', 'wmv', 'mpg', 'mpeg', 'flv'},
  'music': {...audioExt, 'mid', 'aiff', 'wv'},
  'archives': {...archiveExt, 'cab', 'img', 'tgz'},
  'programs': {'exe', 'msi', 'bat', 'cmd', 'lnk', 'apk', 'dmg', 'pkg'},
};

class SearchBox extends StatefulWidget {
  const SearchBox({super.key});
  @override
  State<SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<SearchBox> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final Pane _pane = app.pane;
  Found _found = Found.none;

  /// Results by page; [_old] ones stay on the screen until new ones are there.
  var _pages = <int, List<Hit>>{}, _old = <int, List<Hit>>{};
  int _cursor = 0;
  bool _here = false, _answered = false;

  /// 'folders', a key of [searchKinds], or null for everything.
  String? _kind;
  Order _order = Order.best;
  int _revision = 0;

  /// Files that turned out to be gone.
  final _gone = <String>{};

  double get _row => 52 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);

  @override
  void initState() {
    super.initState();
    _revision = app.search.revision;
    app.search.addListener(_news);
  }

  @override
  void dispose() {
    app.search.removeListener(_news);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _news() {
    if (!mounted) return;
    if (_revision != app.search.revision) {
      _revision = app.search.revision;
      if (_asked) unawaited(_run(again: true));
    }
    setState(() {});
  }

  bool get _asked => _text.text.trim().isNotEmpty;

  Hit? _hit(int i) {
    final n = i ~/ SearchService.page, k = i % SearchService.page;
    return _pages[n]?.elementAtOrNull(k) ?? _old[n]?.elementAtOrNull(k);
  }

  /// [again]: the same question, since files came or went.
  Future<void> _run({bool again = false}) async {
    final f = await app.search.query(Ask(_text.text,
        types: searchKinds[_kind], kind: _kind == 'folders' ? Kind.folder : null, order: _order, under: _here ? _pane.path : null, conn: _here ? _pane.conn?.id ?? '' : ''));
    if (!mounted || f.id < 0) return;
    final at = again ? _hit(_cursor)?.path : null;
    setState(() {
      _answered = true;
      _old = again ? {..._old, ..._pages} : {};
      _found = f;
      _pages = {0: f.first};
      final now = at == null ? -1 : f.first.indexWhere((h) => h.path == at);
      _cursor = now >= 0 ? now : (again ? min(_cursor, max(0, f.total - 1)) : 0);
    });
    if (!again && _scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_check(f.first));
  }

  void _want(int page) {
    if (_pages.containsKey(page)) return;
    _pages[page] = const [];
    final f = _found;
    app.search.more(f, page * SearchService.page).then((l) {
      if (!mounted || f.id != _found.id) return;
      if (l.isEmpty) return;
      setState(() => _pages[page] = l);
      unawaited(_check(l));
    });
  }

  /// Drops what was deleted unseen, such as by another app on a phone.
  Future<void> _check(List<Hit> hits) async {
    for (final h in hits) {
      if (!mounted) return;
      if (h.conn.isNotEmpty || !h.local || _gone.contains(h.path)) continue;
      if ((await FileStat.stat(longPath(h.path))).type != FileSystemEntityType.notFound) continue;
      // Links that lead nowhere are still there.
      if (await FileSystemEntity.type(longPath(h.path), followLinks: false) != FileSystemEntityType.notFound) continue;
      app.search.touched(h.path);
      if (mounted) setState(() => _gone.add(h.path));
    }
  }

  ConnSpec? _conn(Hit h) => app.connections.where((c) => c.id == h.conn).firstOrNull;

  void _show(Hit h) {
    final c = _conn(h);
    if (h.conn.isNotEmpty && c == null) return;
    Navigator.pop(context);
    if (h.isDir) {
      _pane.go(c, h.path);
    } else {
      _pane.go(c, _up(h), select: h.path);
    }
  }

  String _up(Hit h) => (h.conn.isEmpty ? p.context : p.posix).dirname(h.path);

  /// Opens the file itself and leaves the search as it is.
  Future<void> _open(Hit h) async {
    final e = Entry(h.path, h.name, h.isDir, h.size, h.modified);
    // An archive on Android and files on servers need their folder.
    if (h.isDir || h.conn.isNotEmpty || !Native.supported || !opensInApp(e)) return _show(h);
    if (!await app.openFile(h.path)) app.say(tr('cannotOpen'));
  }

  void _move(int d) {
    if (_found.total == 0) return;
    setState(() => _cursor = (_cursor + d).clamp(0, _found.total - 1));
    if (!_scroll.hasClients) return;
    final top = _cursor * _row, pos = _scroll.position;
    if (top < pos.pixels) pos.jumpTo(top);
    if (top + _row > pos.pixels + pos.viewportDimension) pos.jumpTo(min(top + _row - pos.viewportDimension, pos.maxScrollExtent));
  }

  Future<void> _menu(Hit h, Offset at) async {
    PopupMenuItem<VoidCallback> item(String label, IconData icon, VoidCallback f) => PopupMenuItem(
        value: f, height: touchUi ? 46 : 34, child: Row(children: [Icon(icon, size: 18), const SizedBox(width: 12), Flexible(child: Text(label))]));
    final f = await showMenu<VoidCallback>(context: context, position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy), items: [
      if (!h.isDir && h.conn.isEmpty) item(tf('openFile'), Icons.open_in_new, () => _open(h)),
      item(h.isDir ? tr('open') : tf('showIn'), Icons.folder_open_outlined, () => _show(h)),
      item(tf('copyPath'), Icons.copy, () => Clipboard.setData(ClipboardData(text: h.path))),
    ]);
    f?.call();
  }

  void _set(void Function() f) {
    setState(f);
    if (_asked) unawaited(_run());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context), phone = size.width < 700;
    final faint = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    final open = SingleActivator(LogicalKeyboardKey.enter, control: !Platform.isMacOS, meta: Platform.isMacOS);
    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: phone ? const EdgeInsets.all(8) : const EdgeInsets.fromLTRB(24, 56, 24, 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 920, maxHeight: max(320, size.height * (phone ? 1 : 0.8))),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () => _move(10),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _move(-10),
            open: () {
              if (_hit(_cursor) case final h? when _asked) unawaited(_open(h));
            },
          },
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                controller: _text,
                autofocus: true,
                autocorrect: false,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: tr('search'),
                  suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_text.text.isNotEmpty)
                      IconButton(
                          onPressed: () {
                            _text.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close, size: 18)),
                    IconButton(tooltip: tf('help'), onPressed: () => _help(context), icon: const Icon(Icons.help_outline, size: 18)),
                  ]),
                ),
                onChanged: (_) {
                  setState(() {});
                  if (_asked) unawaited(_run());
                },
                onSubmitted: (_) {
                  if (_hit(_cursor) case final h? when _asked) _show(h);
                },
              ),
            ),
            SizedBox(
              height: 36,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final k in [null, 'folders', ...searchKinds.keys])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(tf(k ?? 'all'), style: const TextStyle(fontSize: 12.5)),
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                      selected: _kind == k,
                      onSelected: (_) => _set(() => _kind = k),
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
              child: Row(children: [
                if (!_pane.isHome) ...[
                  _scope(cs, !_here, tr('searchAll'), () => _set(() => _here = false)),
                  _scope(cs, _here, tr('searchHere'), () => _set(() => _here = true)),
                  const SizedBox(width: 8),
                ],
                Expanded(child: Text(_status, maxLines: 1, overflow: TextOverflow.ellipsis, style: faint)),
                PopupMenuButton<Order>(
                  tooltip: tf('order'),
                  initialValue: _order,
                  onSelected: (o) => _set(() => _order = o),
                  itemBuilder: (_) => [for (final o in Order.values) PopupMenuItem(value: o, height: touchUi ? 46 : 34, child: Text(tf(o.name)))],
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.sort, size: 17, color: cs.onSurfaceVariant),
                      const SizedBox(width: 5),
                      Text(tf(_order.name), style: faint),
                    ]),
                  ),
                ),
              ]),
            ),
            const Divider(),
            Flexible(
              child: !_asked || (_found.total == 0 && _answered)
                  ? Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(!_asked ? tf('start') : (app.search.building ? _reading : tr('noResults')), textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)))
                  : Scrollbar(
                      controller: _scroll,
                      child: ListView.builder(
                        controller: _scroll,
                        itemExtent: _row,
                        itemCount: _found.total,
                        itemBuilder: (_, i) => _line(i, cs, phone, faint),
                      ),
                    ),
            ),
          ]),
        ),
      ),
    );
  }

  static String _number(int n) => '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  String get _reading => tf('reading', [_number(app.search.indexed)]);

  String get _status {
    if (!_asked) return app.search.building ? _reading : tr('items', [_number(app.search.indexed)]);
    if (!_answered) return '';
    final ms = _found.took.inMicroseconds / 1000;
    final n = '${tf('found', [_number(_found.total)])}  ·  ${ms < 10 ? ms.toStringAsFixed(1) : ms.round()} ms';
    return app.search.building ? '$n  ·  $_reading' : n;
  }

  Widget _scope(ColorScheme cs, bool on, String label, VoidCallback f) => InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: f,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Text(label,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: on ? FontWeight.w600 : null, color: on ? cs.primary : cs.onSurfaceVariant)),
        ),
      );

  Widget _line(int i, ColorScheme cs, bool phone, TextStyle faint) {
    _want(i ~/ SearchService.page);
    final h = _hit(i);
    if (h == null) return const SizedBox();
    final (ic, col) = iconFor(Entry(h.path, h.name, h.isDir, h.size, h.modified), cs);
    final gone = _gone.contains(h.path);
    final where = h.conn.isEmpty ? _up(h) : '${_conn(h)?.label ?? ''}: ${_up(h)}';
    return Opacity(
      opacity: gone ? 0.4 : 1,
      child: Material(
        color: i == _cursor && !touchUi ? cs.primary.withValues(alpha: 0.14) : Colors.transparent,
        child: InkWell(
          onTap: gone ? null : () => _show(h),
          onSecondaryTapUp: (d) => _menu(h, d.globalPosition),
          onLongPress: !touchUi
              ? null
              : () {
                  final box = context.findRenderObject()! as RenderBox;
                  unawaited(_menu(h, box.localToGlobal(box.size.center(Offset.zero))));
                },
          child: Padding(
            padding: const EdgeInsets.only(left: 14, right: 6),
            child: Row(children: [
              Icon(ic, color: col),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(marked(h.name, _text.text, cs), maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: faint),
                ]),
              ),
              if (!phone) ...[
                SizedBox(width: 84, child: Text(h.isDir ? '' : formatSize(h.size), textAlign: TextAlign.right, maxLines: 1, style: faint)),
                SizedBox(width: 128, child: Text(formatDate(h.modified), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.clip, style: faint)),
              ],
              if (!h.isDir && h.conn.isEmpty)
                IconButton(tooltip: phone ? null : '${tf('openFile')} (${keysText('Ctrl+Enter')})', onPressed: gone ? null : () => _open(h), icon: Icon(Icons.open_in_new, size: 18, color: cs.onSurfaceVariant))
              else
                const SizedBox(width: 40),
            ]),
          ),
        ),
      ),
    );
  }
}

/// [name] with the words of [query] in it made bold.
TextSpan marked(String name, String query, ColorScheme cs) {
  final words = [
    for (final w in query.replaceAll('"', ' ').split(RegExp(r'[\s|*?]+')))
      if (w.isNotEmpty && !w.startsWith('!') && !w.contains(RegExp(r'[:\\/]'))) w.toLowerCase()
  ];
  final low = name.toLowerCase();
  // Some letters change their length with their case; then nothing is marked.
  if (words.isEmpty || low.length != name.length) return TextSpan(text: name);
  final on = List.filled(name.length, false);
  for (final w in words) {
    for (var i = low.indexOf(w); i >= 0; i = low.indexOf(w, i + 1)) {
      on.fillRange(i, i + w.length, true);
    }
  }
  final out = <TextSpan>[];
  for (var i = 0; i < name.length;) {
    var j = i;
    while (j < name.length && on[j] == on[i]) {
      j++;
    }
    out.add(TextSpan(text: name.substring(i, j), style: on[i] ? TextStyle(fontWeight: FontWeight.w700, color: cs.primary) : null));
    i = j;
  }
  return TextSpan(children: out);
}

Future<void> _help(BuildContext context) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tf('help')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (example, key) in [
              ('budget 2026', 'hBoth'),
              ('"annual report"', 'hPhrase'),
              ('cat|dog', 'hEither'),
              ('report !draft', 'hNot'),
              ('*.pdf', 'hType'),
              (Platform.isWindows ? r'work\ report' : 'work/ report', 'hInside'),
              ('size:>10mb', 'hSize'),
              ('date:today  date:week  date:2026-05', 'hDate'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(example, style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(c).colorScheme.primary)),
                  Text(tf(key), style: const TextStyle(fontSize: 13)),
                ]),
              ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('close')))],
      ),
    );
