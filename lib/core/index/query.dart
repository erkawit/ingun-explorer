import 'dart:typed_data';

import 'names.dart';

enum Kind { file, folder }

/// One form of a word that is looked for, or a pattern with `*` and `?`. Then
/// [bytes] is a part that each fitting name holds, if there is one.
class Word {
  Word(this.bytes, [this.glob]);
  final Uint8List bytes;
  final RegExp? glob;
}

/// What someone typed into the search, taken apart:
///
///     budget 2026          both words, in any order
///     "annual report"      with the space
///     cat|dog              one or the other
///     !draft               without this word
///     *.pdf  photo?.jpg    patterns for the whole name
///     work\2026\           inside of such a folder
///     ext:pdf;docx         types
///     size:>10mb  size:1mb..5mb
///     date:today  date:week  date:2026  date:>2026-05-01
///     file:  folder:       only files, only folders
class Query {
  Query(String text, {Iterable<String>? types, Kind? only, DateTime? now}) {
    kind = only;
    if (types != null) exts = {for (final t in types) _ext(t)};
    for (final part in _parts(text)) {
      _take(part, now ?? DateTime.now());
    }
    // The longest word first: it is found fastest and leaves the fewest names.
    int weight(List<Word> t) => t.any((w) => w.glob != null) ? t.map((w) => w.bytes.length).reduce((a, b) => a < b ? a : b) : t.map((w) => w.bytes.length).reduce((a, b) => a < b ? a : b) * 4 - t.length;
    leads = [for (final t in terms) for (final w in t) if (w.glob == null) w.bytes];
    terms.sort((a, b) => weight(b) - weight(a));
  }

  /// Each needs one of its words in the name.
  final terms = <List<Word>>[];
  final not = <List<Word>>[];

  /// Paths cut at their separators.
  final paths = <List<Uint8List>>[];
  Kind? kind;
  Set<int>? exts;
  int minSize = 0, maxSize = -1;

  /// Seconds since 1970; 0 = no limit.
  int after = 0, before = 0;

  /// Something typed can fit no file at all.
  bool never = false;

  /// Plain words, whose appearance at the start of a name counts more.
  late final List<Uint8List> leads;

  bool get filtered => kind != null || exts != null || minSize > 0 || maxSize >= 0 || after > 0 || before > 0 || not.isNotEmpty || never;
  bool get isEmpty => terms.isEmpty && paths.isEmpty && !filtered;

  static Iterable<String> _parts(String s) sync* {
    final b = StringBuffer();
    var quoted = false, any = false;
    for (final r in s.runes) {
      final c = String.fromCharCode(r);
      if (c == '"') {
        quoted = !quoted;
        any = true;
      } else if (!quoted && c.trim().isEmpty) {
        if (b.isNotEmpty) yield '${any ? '"' : ''}$b';
        b.clear();
        any = false;
      } else {
        b.write(c);
      }
    }
    if (b.isNotEmpty) yield '${any ? '"' : ''}$b';
  }

  static int _ext(String s) {
    s = s.trim();
    if (s.startsWith('*')) s = s.substring(1);
    if (s.startsWith('.')) s = s.substring(1);
    var k = 0;
    final b = foldBytes(s);
    for (var i = b.length > 7 ? b.length - 7 : 0; i < b.length; i++) {
      k = k << 8 | b[i];
    }
    return k == 0 ? -1 : k;
  }

  static List<Word> _words(String s, {bool quoted = false}) => [
        for (final t in quoted ? [s] : s.split('|'))
          if (t.contains('*') || t.contains('?'))
            Word(_plain(t), RegExp('^${RegExp.escape(t).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}\$', caseSensitive: false, unicode: true, dotAll: true))
          else if (t.isNotEmpty)
            // ASCII ignores case; of other scripts these three forms are found.
            for (final v in {for (final v in {t, t.toLowerCase(), t.toUpperCase()}) String.fromCharCodes(foldBytes(v))}) Word(Uint8List.fromList(v.codeUnits)),
      ];

  /// The longest part of a pattern without `*` and `?`. Only ASCII: other
  /// scripts may differ in case.
  static Uint8List _plain(String t) {
    final parts = [for (final x in t.split(RegExp('[*?]'))) if (x.codeUnits.every((c) => c < 128)) x];
    return foldBytes(parts.fold('', (a, b) => b.length > a.length ? b : a));
  }

  static final _onlyExt = RegExp(r'^\*\.([\w-]{1,7})$');

  void _take(String s, DateTime now) {
    final quoted = s.startsWith('"');
    if (quoted) s = s.substring(1);
    if (!quoted) {
      if (s.length > 1 && s.startsWith('!')) {
        final w = _words(s.substring(1));
        if (w.isNotEmpty) not.add(w);
        return;
      }
      final colon = s.indexOf(':');
      if (colon > 0 && _option(s.substring(0, colon).toLowerCase(), s.substring(colon + 1), now)) return;
      final e = _onlyExt.firstMatch(s);
      if (e != null && exts == null) {
        // Much quicker than a pattern.
        exts = {_ext(e[1]!)};
        return;
      }
    }
    if (s.contains('/') || s.contains(r'\')) {
      paths.add([for (final x in s.split(RegExp(r'[\\/]+'))) foldBytes(x)]);
      return;
    }
    final w = _words(s, quoted: quoted);
    if (w.isNotEmpty) terms.add(w);
  }

  bool _option(String key, String v, DateTime now) {
    switch (key) {
      case 'ext' || 'type':
        final now = {for (final x in v.split(RegExp('[;,|]'))) if (x.trim().isNotEmpty) _ext(x)};
        if (now.isNotEmpty) exts = exts == null ? now : exts!.intersection(now);
        return true;
      case 'file' || 'files':
        kind = Kind.file;
      case 'folder' || 'folders' || 'dir':
        kind = Kind.folder;
      case 'size':
        _range(v, _size, (lo, hi) {
          if (lo != null) minSize = lo;
          if (hi != null) maxSize = hi;
        });
        return true;
      case 'date' || 'dm':
        _date(v.toLowerCase(), now);
        return true;
      default:
        return false;
    }
    if (v.isNotEmpty) _take(v, now);
    return true;
  }

  /// `>a`, `<b`, `a..b`, or `a` for at least that.
  static void _range(String v, int? Function(String) read, void Function(int? lo, int? hi) set) {
    final two = v.split('..');
    if (two.length == 2) return set(read(two[0]), read(two[1]));
    final n = read(v.replaceFirst(RegExp('^[<>]=?'), ''));
    if (n == null) return;
    v.startsWith('<') ? set(null, n) : set(n, null);
  }

  static int? _size(String s) {
    final m = RegExp(r'^([\d.]+)\s*([kmgt]?)i?b?$', caseSensitive: false).firstMatch(s.trim());
    final n = m == null ? null : double.tryParse(m[1]!);
    return n == null ? null : (n * (1 << const {'': 0, 'k': 10, 'm': 20, 'g': 30, 't': 40}[m![2]!.toLowerCase()]!)).round();
  }

  void _date(String v, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    int s(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    switch (v) {
      case 'today':
        after = s(today);
      case 'yesterday':
        after = s(DateTime(now.year, now.month, now.day - 1));
        before = s(today);
      case 'week':
        after = s(DateTime(now.year, now.month, now.day - 6));
      case 'month':
        after = s(DateTime(now.year, now.month, now.day - 29));
      case 'year':
        after = s(DateTime(now.year - 1, now.month, now.day));
      default:
        final two = v.split('..');
        final a = _day(two.first.replaceFirst(RegExp('^[<>]=?'), '')), b = two.length == 2 ? _day(two.last) : null;
        if (two.length == 2) {
          if (a != null) after = s(a.$1);
          if (b != null) before = s(b.$2);
        } else if (a == null) {
          // Still being typed.
        } else if (v.startsWith('<')) {
          before = s(a.$1);
        } else if (v.startsWith('>')) {
          after = s(a.$1);
        } else {
          after = s(a.$1);
          before = s(a.$2);
        }
    }
  }

  /// A year, month or day, and what comes after it.
  static (DateTime, DateTime)? _day(String s) {
    final m = RegExp(r'^(\d{4})(?:-(\d{1,2})(?:-(\d{1,2}))?)?$').firstMatch(s);
    if (m == null) return null;
    var y = int.parse(m[1]!);
    // Thai calendar years are 543 ahead.
    if (y > 2400) y -= 543;
    final mo = int.tryParse(m[2] ?? ''), d = int.tryParse(m[3] ?? '');
    return (DateTime(y, mo ?? 1, d ?? 1), mo == null ? DateTime(y + 1) : (d == null ? DateTime(y, mo + 1) : DateTime(y, mo, d + 1)));
  }
}
