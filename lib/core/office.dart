import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'zip.dart';

/// What a document holds, simple enough to draw: used by the preview.
sealed class Block {}

enum ParaAlign { start, center, end, justify }

class Run {
  Run(this.text, {this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.size, this.color, this.raised = 0});
  final String text;
  final bool bold, italic, underline, strike;

  /// In points.
  final double? size;

  /// 0xRRGGBB
  final int? color;

  /// 1 above the line, -1 below it.
  final int raised;
}

class Para extends Block {
  Para(this.runs, {this.align = ParaAlign.start, this.indent = 0, this.bullet = '', this.heading = 0});
  final List<Run> runs;
  final ParaAlign align;

  /// In points.
  final double indent;
  final String bullet;
  final int heading;
  String get text => runs.map((r) => r.text).join();
}

class Picture extends Block {
  Picture(this.bytes, {this.width});
  final Uint8List bytes;

  /// In points.
  final double? width;
}

class Grid extends Block {
  Grid(this.rows, this.widths);
  final List<List<GridCell>> rows;

  /// Relative column widths; empty when unknown.
  final List<double> widths;
}

class GridCell {
  GridCell(this.blocks, {int span = 1, this.color}) : span = span.clamp(1, mostCells);

  /// Word allows no more in a row; a document may claim anything.
  static const mostCells = 63;
  final List<Block> blocks;
  final int span;
  final int? color;
}

/// A document in one of three shapes.
sealed class Office {}

class TextDocument extends Office {
  TextDocument(this.blocks, {this.cut = false, this.plain = false});
  final List<Block> blocks;
  final bool cut;

  /// Only the words are known, not how they look.
  final bool plain;
}

class Sheet {
  Sheet(this.name, this.rows, {this.cut = false});
  final String name;
  final List<List<String>> rows;
  final bool cut;
}

class Workbook extends Office {
  Workbook(this.sheets);
  final List<Sheet> sheets;
}

/// Something on a slide; the numbers are parts of the slide's size.
class SlideItem {
  SlideItem(this.x, this.y, this.w, this.h, {this.paras = const [], this.picture, this.fill, this.middle = false});
  final double x, y, w, h;
  final List<Para> paras;
  final Uint8List? picture;
  final int? fill;
  final bool middle;
}

class Slide {
  Slide(this.items, {this.back});
  final List<SlideItem> items;
  final int? back;
}

class Deck extends Office {
  Deck(this.width, this.height, this.slides);

  /// In points.
  final double width, height;
  final List<Slide> slides;
}

const officeExt = {'docx', 'docm', 'dotx', 'xlsx', 'xlsm', 'pptx', 'ppsx', 'pptm', 'odt', 'ods', 'odp', 'rtf', 'doc', 'csv', 'tsv'};

const _mostBlocks = 2000, _mostRows = 1000, _mostColumns = 60, _mostSheets = 12, _mostSlides = 150;

/// Reads a document. Heavy; run it away from the main isolate.
Office readOffice(Uint8List b, String ext, String Function(Uint8List) decode) => switch (ext) {
      'csv' || 'tsv' => Workbook([_csv(decode(b), ext == 'tsv')]),
      'rtf' => _rtf(b),
      'doc' => b.length > 4 && b[0] == 0x7B ? _rtf(b) : _doc(b),
      'xlsx' || 'xlsm' => _Xlsx(Zip(b)).read(),
      'pptx' || 'ppsx' || 'pptm' => _Pptx(Zip(b)).read(),
      'odt' || 'ods' || 'odp' => _Odf(Zip(b)).read(ext),
      _ => _Docx(Zip(b)).read(),
    };

// ---- shared helpers

extension on XmlNode {
  Iterable<XmlElement> kids([String? name]) => children.whereType<XmlElement>().where((e) => name == null || e.name.local == name);
  XmlElement? kid(String name) => kids(name).firstOrNull;
  XmlElement? path(List<String> names) {
    XmlNode? n = this;
    for (final x in names) {
      n = n?.kid(x);
    }
    return n as XmlElement?;
  }

  /// An attribute by its name without the prefix.
  String? at(String name) {
    for (final a in attributes) {
      if (a.name.local == name) return a.value;
    }
    return null;
  }

  Iterable<XmlElement> deep(String name) => descendants.whereType<XmlElement>().where((e) => e.name.local == name);
}

XmlDocument? _xml(Zip z, String name) {
  // As a tree it takes some fifty times the memory.
  final b = z.read(name, most: Platform.isAndroid || Platform.isIOS ? 6 << 20 : 16 << 20);
  return b == null ? null : XmlDocument.parse(utf8.decode(b, allowMalformed: true));
}

/// A picture, or null if it is missing or too large to show.
Uint8List? _image(Zip z, String name) {
  try {
    return z.read(name);
  } on FormatException {
    return null;
  }
}

/// Links from one part to others, by id, as full paths.
Map<String, String> _links(Zip z, String part) {
  final slash = part.lastIndexOf('/');
  final dir = slash < 0 ? '' : part.substring(0, slash + 1);
  final x = _xml(z, '${dir}_rels/${part.substring(slash + 1)}.rels');
  return {
    for (final r in x?.rootElement.kids('Relationship') ?? const <XmlElement>[])
      if (r.at('TargetMode') != 'External') r.at('Id') ?? '': _resolve(dir, r.at('Target') ?? '')
  };
}

String _resolve(String dir, String to) {
  if (to.startsWith('/')) return to.substring(1);
  final out = <String>[];
  for (final s in '$dir$to'.split('/')) {
    if (s == '..') {
      if (out.isNotEmpty) out.removeLast();
    } else if (s.isNotEmpty && s != '.') {
      out.add(s);
    }
  }
  return out.join('/');
}

int? _hex(String? s) => s == null || s.length != 6 ? null : int.tryParse(s, radix: 16);
double? _num(String? s) => s == null ? null : double.tryParse(s);

/// Pictures Flutter can draw; the drawing formats of Windows (EMF, WMF) are not.
bool _drawable(String name) => RegExp(r'\.(png|jpe?g|gif|bmp|webp)$', caseSensitive: false).hasMatch(name);

// Thai is a "complex script" to Office, which keeps a separate size and weight for it.
final _complex = RegExp(r'[\u0590-\u08FF\u0E00-\u0EFF]');

// ---- Word

class _Look {
  const _Look({this.b, this.bCs, this.i, this.u, this.strike, this.sz, this.szCs, this.color, this.raised});
  final bool? b, bCs, i, u, strike;
  final double? sz, szCs;
  final int? color, raised;

  _Look over(_Look o) => _Look(
      b: b ?? o.b, bCs: bCs ?? o.bCs, i: i ?? o.i, u: u ?? o.u, strike: strike ?? o.strike, sz: sz ?? o.sz, szCs: szCs ?? o.szCs, color: color ?? o.color, raised: raised ?? o.raised);

  Run run(String t) {
    final c = _complex.hasMatch(t);
    return Run(t,
        bold: (c ? bCs ?? b : b) ?? false, italic: i ?? false, underline: u ?? false, strike: strike ?? false, size: c ? szCs ?? sz : sz, color: color, raised: raised ?? 0);
  }
}

class _Style {
  _Style(this.look, this.align, this.indent, this.heading, this.num);
  final _Look look;
  final ParaAlign? align;
  final double? indent;
  final int heading;
  final (String, int)? num;
}

class _Docx {
  _Docx(this.z);
  final Zip z;
  final _styles = <String, XmlElement>{};
  final _made = <String, _Style>{};
  final _nums = <String, Map<int, (String, String, int, double)>>{};
  final _counts = <String, List<int>>{};
  var _links0 = <String, String>{};
  _Look _base = const _Look(sz: 11, szCs: 11);
  String? _normal;
  int _left = _mostBlocks;

  TextDocument read() {
    final main = z.names.contains('word/document.xml') ? 'word/document.xml' : z.names.firstWhere((n) => n.startsWith('word/document') && n.endsWith('.xml'));
    _links0 = _links(z, main);
    final styles = _xml(z, 'word/styles.xml');
    if (styles != null) {
      final d = styles.rootElement.path(['docDefaults', 'rPrDefault', 'rPr']);
      if (d != null) _base = _look(d).over(const _Look(sz: 10, szCs: 10));
      for (final s in styles.rootElement.kids('style')) {
        _styles[s.at('styleId') ?? ''] = s;
        if (s.at('type') == 'paragraph' && s.at('default') == '1') _normal = s.at('styleId');
      }
    }
    _readNumbers();
    final body = _xml(z, main)!.rootElement.kid('body')!;
    final out = <Block>[];
    _blocks(body, out);
    return TextDocument(out, cut: _left <= 0);
  }

  void _readNumbers() {
    final x = _xml(z, 'word/numbering.xml')?.rootElement;
    if (x == null) return;
    final kinds = <String, Map<int, (String, String, int, double)>>{
      for (final a in x.kids('abstractNum'))
        a.at('abstractNumId') ?? '': {
          for (final l in a.kids('lvl'))
            int.tryParse(l.at('ilvl') ?? '') ?? 0: (
              l.kid('numFmt')?.at('val') ?? 'decimal',
              l.kid('lvlText')?.at('val') ?? '',
              int.tryParse(l.kid('start')?.at('val') ?? '') ?? 1,
              (_num(l.path(['pPr', 'ind'])?.at('left') ?? l.path(['pPr', 'ind'])?.at('start')) ?? 0) / 20,
            )
        }
    };
    for (final n in x.kids('num')) {
      _nums[n.at('numId') ?? ''] = kinds[n.kid('abstractNumId')?.at('val')] ?? const {};
    }
  }

  static bool? _flag(XmlElement p, String name) {
    final e = p.kid(name);
    if (e == null) return null;
    final v = e.at('val');
    return v == null || (v != '0' && v != 'false' && v != 'none');
  }

  static _Look _look(XmlElement p) {
    double? half(String n) {
      final v = _num(p.kid(n)?.at('val'));
      return v == null ? null : v / 2;
    }

    return _Look(
        b: _flag(p, 'b'),
        bCs: _flag(p, 'bCs'),
        i: _flag(p, 'i'),
        u: _flag(p, 'u'),
        strike: _flag(p, 'strike'),
        sz: half('sz'),
        szCs: half('szCs'),
        color: _hex(p.kid('color')?.at('val')),
        raised: switch (p.kid('vertAlign')?.at('val')) { 'superscript' => 1, 'subscript' => -1, _ => null });
  }

  static ParaAlign? _align(XmlElement? p) => switch (p?.kid('jc')?.at('val')) {
        'center' => ParaAlign.center,
        'right' || 'end' => ParaAlign.end,
        'both' || 'distribute' || 'thaiDistribute' => ParaAlign.justify,
        'left' || 'start' => ParaAlign.start,
        _ => null,
      };

  static double? _indent(XmlElement? p) {
    final i = p?.kid('ind');
    final v = _num(i?.at('left') ?? i?.at('start'));
    return v == null ? null : v / 20;
  }

  static (String, int)? _number(XmlElement? p) {
    final n = p?.kid('numPr'), id = n?.kid('numId')?.at('val');
    return id == null ? null : (id, int.tryParse(n!.kid('ilvl')?.at('val') ?? '') ?? 0);
  }

  _Style _style(String? id, [int depth = 0]) {
    if (id == null || depth > 12) return _Style(_base, null, null, 0, null);
    final done = _made[id];
    if (done != null) return done;
    final s = _styles[id];
    if (s == null) return _style(null);
    final under = _style(s.kid('basedOn')?.at('val'), depth + 1);
    final p = s.kid('pPr'), r = s.kid('rPr');
    final outline = int.tryParse(p?.kid('outlineLvl')?.at('val') ?? '');
    return _made[id] = _Style((r == null ? const _Look() : _look(r)).over(under.look), _align(p) ?? under.align, _indent(p) ?? under.indent,
        outline == null || outline > 8 ? under.heading : outline + 1, _number(p) ?? under.num);
  }

  void _blocks(XmlElement parent, List<Block> out) {
    for (final e in parent.kids()) {
      if (_left <= 0) return;
      switch (e.name.local) {
        case 'p':
          _para(e, out);
        case 'tbl':
          _table(e, out);
        case 'sdt':
          final c = e.kid('sdtContent');
          if (c != null) _blocks(c, out);
        case 'customXml' || 'ins' || 'smartTag':
          _blocks(e, out);
      }
    }
  }

  void _para(XmlElement p, List<Block> out) {
    _left--;
    final pr = p.kid('pPr');
    final style = _style(pr?.kid('pStyle')?.at('val') ?? _normal);
    final runs = <Run>[], after = <Block>[];
    _runs(p, style.look, runs, after);
    final num = _number(pr) ?? style.num;
    final (bullet, step) = num == null || runs.every((r) => r.text.trim().isEmpty) ? ('', 0.0) : _bullet(num);
    if (runs.isNotEmpty || after.isEmpty) {
      out.add(Para(runs, align: _align(pr) ?? style.align ?? ParaAlign.start, indent: max(0, _indent(pr) ?? (num == null ? style.indent : null) ?? step), bullet: bullet, heading: style.heading));
    }
    out.addAll(after);
  }

  (String, double) _bullet((String, int) n) {
    final (id, level) = n;
    final levels = _nums[id];
    final l = levels?[level];
    if (l == null) return ('', 0);
    final (format, text, _, indent) = l;
    if (format == 'none') return ('', indent);
    // Word draws its bullets with symbol fonts that others lack.
    if (format == 'bullet') return (const ['•', '◦', '▪'][level % 3], indent);
    final c = _counts.putIfAbsent(id, () => [for (var i = 0; i < 9; i++) (levels![i]?.$3 ?? 1) - 1]);
    c[level]++;
    for (var i = level + 1; i < 9; i++) {
      c[i] = (levels![i]?.$3 ?? 1) - 1;
    }
    return (text.replaceAllMapped(RegExp(r'%(\d)'), (m) {
      final i = int.parse(m[1]!) - 1;
      return i < 0 ? '' : _count(max(1, c[i]), levels![i]?.$1 ?? 'decimal');
    }), indent);
  }

  static String _count(int n, String format) {
    String letters(String set) => set[(n - 1) % set.length] * ((n - 1) ~/ set.length + 1);
    String roman() {
      const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
      const s = ['m', 'cm', 'd', 'cd', 'c', 'xc', 'l', 'xl', 'x', 'ix', 'v', 'iv', 'i'];
      var left = n;
      final out = StringBuffer();
      for (var i = 0; i < v.length; i++) {
        while (left >= v[i]) {
          out.write(s[i]);
          left -= v[i];
        }
      }
      return '$out';
    }

    return switch (format) {
      'lowerLetter' => letters('abcdefghijklmnopqrstuvwxyz'),
      'upperLetter' => letters('ABCDEFGHIJKLMNOPQRSTUVWXYZ'),
      'lowerRoman' => roman(),
      'upperRoman' => roman().toUpperCase(),
      'thaiLetters' => letters('กขคงจฉชซฌญฎฏฐฑฒณดตถทธนบปผฝพฟภมยรลวศษสหฬอฮ'),
      'thaiNumbers' => String.fromCharCodes([for (final d in '$n'.codeUnits) d - 48 + 0x0E50]),
      'decimalZero' => '$n'.padLeft(2, '0'),
      _ => '$n',
    };
  }

  void _runs(XmlElement parent, _Look look, List<Run> runs, List<Block> after) {
    for (final e in parent.kids()) {
      switch (e.name.local) {
        case 'r':
          final pr = e.kid('rPr');
          if (pr != null && _flag(pr, 'vanish') == true) continue;
          final character = pr?.kid('rStyle')?.at('val');
          var l = look;
          if (character != null && _styles[character]?.kid('rPr') != null) l = _look(_styles[character]!.kid('rPr')!).over(l);
          if (pr != null) l = _look(pr).over(l);
          final t = StringBuffer();
          _run(e, t, after);
          if (t.isNotEmpty) runs.add(l.run('$t'));
        case 'pPr' || 'del' || 'moveFrom':
          break;
        default:
          _runs(e, look, runs, after);
      }
    }
  }

  void _run(XmlElement r, StringBuffer t, List<Block> after) {
    for (final c in r.kids()) {
      switch (c.name.local) {
        case 't':
          t.write(c.innerText);
        case 'tab':
          t.write('\t');
        case 'br' || 'cr':
          t.write('\n');
        case 'noBreakHyphen':
          t.write('-');
        case 'drawing' || 'pict' || 'object':
          _drawing(c, after);
        case 'AlternateContent':
          // The same thing twice, for new and old programs.
          final one = c.kid('Choice') ?? c.kid('Fallback');
          if (one != null) _run(one, t, after);
      }
    }
  }

  void _drawing(XmlElement d, List<Block> after) {
    for (final box in d.deep('txbxContent').toList()) {
      _blocks(box, after);
    }
    final wide = _num(d.deep('extent').firstOrNull?.at('cx'));
    for (final b in [...d.deep('blip'), ...d.deep('imagedata')]) {
      final to = _links0[b.at('embed') ?? b.at('id')];
      if (to == null || !_drawable(to)) continue;
      final bytes = _image(z, to);
      if (bytes != null) after.add(Picture(bytes, width: wide == null ? null : wide / 12700));
    }
  }

  void _table(XmlElement t, List<Block> out) {
    final widths = [for (final c in t.kid('tblGrid')?.kids('gridCol') ?? const <XmlElement>[]) _num(c.at('w')) ?? 0.0];
    final rows = <List<GridCell>>[];
    for (final r in t.kids('tr')) {
      if (_left <= 0) break;
      final cells = <GridCell>[];
      for (final c in [...r.kids('tc'), for (final s in r.kids('sdt')) ...?s.kid('sdtContent')?.kids('tc')]) {
        final pr = c.kid('tcPr');
        final merge = pr?.kid('vMerge');
        final inside = <Block>[];
        if (merge == null || merge.at('val') == 'restart') _blocks(c, inside);
        cells.add(GridCell(inside, span: int.tryParse(pr?.kid('gridSpan')?.at('val') ?? '') ?? 1, color: _hex(pr?.kid('shd')?.at('fill'))));
      }
      if (cells.isNotEmpty) rows.add(cells.take(GridCell.mostCells).toList());
    }
    if (rows.isNotEmpty) out.add(Grid(rows, widths.any((w) => w <= 0) ? const [] : widths));
  }
}

// ---- Excel

class _Xlsx {
  _Xlsx(this.z);
  final Zip z;

  Workbook read() {
    final book = _xml(z, 'xl/workbook.xml')!.rootElement;
    final links = _links(z, 'xl/workbook.xml');
    final from1904 = book.kid('workbookPr')?.at('date1904') == '1';
    final shared = [
      for (final s in _xml(z, 'xl/sharedStrings.xml')?.rootElement.kids('si') ?? const <XmlElement>[])
        // Reading aids for Japanese are no part of the text.
        [for (final t in s.deep('t')) if (t.parentElement?.name.local != 'rPh') t.innerText].join()
    ];
    final formats = _formats();
    final out = <Sheet>[];
    for (final s in book.kid('sheets')?.kids('sheet') ?? const <XmlElement>[]) {
      if (out.length >= _mostSheets) break;
      if ((s.at('state') ?? 'visible') != 'visible') continue;
      XmlDocument? x;
      for (final a in s.attributes) {
        if (a.name.local == 'id' && a.name.prefix != null) x = _xml(z, links[a.value] ?? '');
      }
      if (x != null) out.add(_sheet(s.at('name') ?? '', x.rootElement, shared, formats, from1904));
    }
    return Workbook(out);
  }

  List<String> _formats() {
    final x = _xml(z, 'xl/styles.xml')?.rootElement;
    if (x == null) return const [];
    final own = {for (final f in x.kid('numFmts')?.kids('numFmt') ?? const <XmlElement>[]) f.at('numFmtId'): f.at('formatCode') ?? ''};
    const known = {
      '1': '0', '2': '0.00', '3': '#,##0', '4': '#,##0.00', '9': '0%', '10': '0.00%', '14': 'yyyy-mm-dd', '15': 'yyyy-mm-dd', '16': 'yyyy-mm-dd', '17': 'yyyy-mm-dd', //
      '18': 'h:mm', '19': 'h:mm:ss', '20': 'h:mm', '21': 'h:mm:ss', '22': 'yyyy-mm-dd h:mm', '37': '#,##0', '38': '#,##0', '39': '#,##0.00', '40': '#,##0.00',
      '41': '#,##0', '42': '#,##0', '43': '#,##0.00', '44': '#,##0.00', '45': 'h:mm:ss', '46': 'h:mm:ss', '47': 'h:mm:ss'
    };
    return [for (final f in x.kid('cellXfs')?.kids('xf') ?? const <XmlElement>[]) own[f.at('numFmtId')] ?? known[f.at('numFmtId')] ?? ''];
  }

  static int _column(String ref) {
    var n = 0;
    for (final c in ref.codeUnits) {
      if (c < 65 || c > 90) break;
      n = n * 26 + c - 64;
    }
    return n - 1;
  }

  static Sheet _sheet(String name, XmlElement x, List<String> shared, List<String> formats, bool from1904) {
    final rows = <List<String>>[];
    var cut = false;
    for (final r in x.kid('sheetData')?.kids('row') ?? const <XmlElement>[]) {
      final at = (int.tryParse(r.at('r') ?? '') ?? rows.length + 1) - 1;
      if (at >= _mostRows) {
        cut = true;
        break;
      }
      while (rows.length < at) {
        rows.add([]);
      }
      final cells = <String>[];
      for (final c in r.kids('c')) {
        final i = c.at('r') == null ? cells.length : _column(c.at('r')!);
        if (i >= _mostColumns) break;
        while (cells.length <= i) {
          cells.add('');
        }
        final v = c.kid('v')?.innerText ?? '';
        cells[i] = switch (c.at('t')) {
          's' => shared.elementAtOrNull(int.tryParse(v) ?? -1) ?? '',
          'inlineStr' => c.deep('t').map((t) => t.innerText).join(),
          'b' => v == '1' ? 'TRUE' : 'FALSE',
          'str' || 'e' => v,
          _ => showNumber(v, formats.elementAtOrNull(int.tryParse(c.at('s') ?? '') ?? -1) ?? '', from1904: from1904),
        };
      }
      while (cells.isNotEmpty && cells.last.isEmpty) {
        cells.removeLast();
      }
      rows.add(cells);
    }
    while (rows.isNotEmpty && rows.last.isEmpty) {
      rows.removeLast();
    }
    return Sheet(name, rows, cut: cut);
  }
}

/// A cell's number the way its format asks, for the common formats.
String showNumber(String v, String format, {bool from1904 = false}) {
  final n = double.tryParse(v);
  if (n == null) return v;
  // Text in quotes, colours and currency hints say nothing about the kind.
  final f = format.split(';').first.replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]|\\.|_.'), '').toLowerCase();
  final date = RegExp('[yd]').hasMatch(f), time = RegExp('[hs]').hasMatch(f);
  if ((date || time || f.contains('mmm')) && n >= 0 && n < 2958466) {
    final d = DateTime.utc(from1904 ? 1904 : 1899, from1904 ? 1 : 12, from1904 ? 1 : 30).add(Duration(seconds: (n * 86400).round()));
    String two(int x) => '$x'.padLeft(2, '0');
    return [
      if (date || f.contains('mmm')) '${d.year}-${two(d.month)}-${two(d.day)}',
      if (time) '${two(d.hour)}:${two(d.minute)}${f.contains('s') ? ':${two(d.second)}' : ''}',
    ].join(' ');
  }
  final percent = f.contains('%');
  final point = RegExp(r'\.(0+)').firstMatch(f);
  String s;
  if (percent || point != null || RegExp(r'^[#,0\s$฿€£¥]*0').hasMatch(f)) {
    s = (percent ? n * 100 : n).toStringAsFixed(point?.group(1)!.length ?? 0);
  } else {
    // Binary fractions leave tails such as 0.30000000000000004.
    s = double.parse(n.toStringAsPrecision(12)).toString();
    if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
  }
  if (f.contains(',')) s = s.replaceFirstMapped(RegExp(r'^-?\d+'), (m) => m[0]!.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (x) => '${x[1]},'));
  return percent ? '$s%' : s;
}

Sheet _csv(String s, bool tabs) {
  // Excel writes semicolons where the comma is the decimal sign.
  final head = s.split('\n').first;
  final sep = tabs ? '\t' : (';'.allMatches(head).length > ','.allMatches(head).length ? ';' : ',');
  final rows = <List<String>>[];
  var row = <String>[], cell = StringBuffer(), quoted = false;
  void end() {
    if (row.length < _mostColumns) row.add('$cell');
    cell = StringBuffer();
  }

  for (var i = 0; i < s.length && rows.length < _mostRows; i++) {
    final c = s[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < s.length && s[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == sep) {
      end();
    } else if (c == '\n') {
      end();
      rows.add(row);
      row = [];
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (rows.length < _mostRows && (row.isNotEmpty || cell.isNotEmpty)) {
    end();
    rows.add(row);
  }
  return Sheet('', rows, cut: rows.length >= _mostRows);
}

// ---- PowerPoint

class _Pptx {
  _Pptx(this.z);
  final Zip z;
  double _w = 9144000, _h = 6858000;
  var _theme = <String, int>{};

  Deck read() {
    final show = _xml(z, 'ppt/presentation.xml')!.rootElement;
    final links = _links(z, 'ppt/presentation.xml');
    _w = _num(show.kid('sldSz')?.at('cx')) ?? _w;
    _h = _num(show.kid('sldSz')?.at('cy')) ?? _h;
    final slides = <Slide>[];
    for (final s in show.kid('sldIdLst')?.kids('sldId') ?? const <XmlElement>[]) {
      if (slides.length >= _mostSlides) break;
      for (final a in s.attributes) {
        final part = a.name.prefix != null ? links[a.value] : null;
        if (part != null) slides.add(_slide(part));
      }
    }
    return Deck(_w / 12700, _h / 12700, slides);
  }

  final _parts = <String, (XmlElement, Map<String, String>)?>{};
  (XmlElement, Map<String, String>)? _part(String? name) => name == null
      ? null
      : _parts.putIfAbsent(name, () {
          final x = _xml(z, name)?.rootElement;
          return x == null ? null : (x, _links(z, name));
        });

  static String? _link(Map<String, String>? l, String part) => l?.values.where((v) => v.contains(part)).firstOrNull;

  Slide _slide(String name) {
    final x = _xml(z, name)!.rootElement, links = _links(z, name);
    final layout = _part(_link(links, 'slideLayouts/')), master = _part(_link(layout?.$2, 'slideMasters/'));
    _readTheme(_link(master?.$2, 'theme/'));
    final items = <SlideItem>[];
    // What the layouts add: pictures and coloured areas, but not their sample text.
    if (x.at('showMasterSp') != '0') {
      for (final p in [if (layout?.$1.at('showMasterSp') != '0') master, layout]) {
        if (p != null) _tree(p.$1.path(['cSld', 'spTree']), p.$2, items, const [], (1, 0, 0), under: true);
      }
    }
    _tree(x.path(['cSld', 'spTree']), links, items, [?layout?.$1, ?master?.$1], (1, 0, 0));
    int? back;
    for (final p in [x, ?layout?.$1, ?master?.$1]) {
      back ??= _fill(p.path(['cSld', 'bg', 'bgPr'])) ?? _color(p.path(['cSld', 'bg', 'bgRef']));
    }
    return Slide(items, back: back);
  }

  void _readTheme(String? name) {
    final x = name == null ? null : _part(name)?.$1.path(['themeElements', 'clrScheme']);
    _theme = {
      for (final c in x?.kids() ?? const <XmlElement>[])
        c.name.local: _hex(c.kid('srgbClr')?.at('val') ?? c.kid('sysClr')?.at('lastClr')) ?? 0
    };
    _theme.addAll({'bg1': _theme['lt1'] ?? 0xFFFFFF, 'tx1': _theme['dk1'] ?? 0, 'bg2': _theme['lt2'] ?? 0xFFFFFF, 'tx2': _theme['dk2'] ?? 0});
  }

  int? _color(XmlElement? e) {
    if (e == null) return null;
    final own = e.kid('srgbClr'), named = e.kid('schemeClr'), c = own ?? named;
    if (c == null) return null;
    var v = own != null ? _hex(own.at('val')) : _theme[named!.at('val')];
    if (v == null) return null;
    double part(String n, double other) => (_num(c.kid(n)?.at('val')) ?? other * 100000) / 100000;
    final mod = part('lumMod', 1), off = part('lumOff', 0);
    int ch(int s) => (((v! >> s) & 255) * mod + 255 * off).round().clamp(0, 255);
    if (mod != 1 || off != 0) v = ch(16) << 16 | ch(8) << 8 | ch(0);
    return part('alpha', 1) < 0.3 ? null : v;
  }

  int? _fill(XmlElement? p) => _color(p?.kid('solidFill')) ?? _color(p?.path(['gradFill', 'gsLst', 'gs']));

  /// [at] is the scale and shift of the group around.
  void _tree(XmlElement? tree, Map<String, String> links, List<SlideItem> out, List<XmlElement> behind, (double, double, double) at, {bool under = false}) {
    for (final e in tree?.kids() ?? const <XmlElement>[]) {
      switch (e.name.local) {
        case 'sp':
          _shape(e, out, behind, at, under);
        case 'pic':
          final box = _box(e.path(['spPr', 'xfrm']), at), to = links[e.path(['blipFill', 'blip'])?.at('embed')];
          if (box == null || to == null || !_drawable(to)) continue;
          final b = _image(z, to);
          if (b != null) out.add(SlideItem(box.$1, box.$2, box.$3, box.$4, picture: b));
        case 'graphicFrame':
          _frame(e, out, at);
        case 'grpSp':
          final x = e.path(['grpSpPr', 'xfrm']);
          final o = x?.kid('off'), s = x?.kid('ext'), co = x?.kid('chOff'), cs = x?.kid('chExt');
          var inner = at;
          final cw = _num(cs?.at('cx')) ?? 0;
          if (o != null && co != null && cw > 0) {
            final k = (_num(s?.at('cx')) ?? cw) / cw;
            inner = (at.$1 * k, at.$2 + at.$1 * ((_num(o.at('x')) ?? 0) - k * (_num(co.at('x')) ?? 0)), at.$3 + at.$1 * ((_num(o.at('y')) ?? 0) - k * (_num(co.at('y')) ?? 0)));
          }
          _tree(e, links, out, behind, inner, under: under);
        case 'AlternateContent':
          _tree(e.kid('Choice') ?? e.kid('Fallback'), links, out, behind, at, under: under);
      }
    }
  }

  (double, double, double, double)? _box(XmlElement? x, (double, double, double) at) {
    final o = x?.kid('off'), s = x?.kid('ext');
    if (o == null || s == null) return null;
    return (((_num(o.at('x')) ?? 0) * at.$1 + at.$2) / _w, ((_num(o.at('y')) ?? 0) * at.$1 + at.$3) / _h, (_num(s.at('cx')) ?? 0) * at.$1 / _w, (_num(s.at('cy')) ?? 0) * at.$1 / _h);
  }

  static XmlElement? _place(XmlElement sp) => sp.path(['nvSpPr', 'nvPr', 'ph']);

  void _shape(XmlElement sp, List<SlideItem> out, List<XmlElement> behind, (double, double, double) at, bool under) {
    final ph = _place(sp);
    if (under && ph != null) return;
    // A placeholder takes from the layout, then the master, what it does not say.
    final chain = [sp];
    if (ph != null) {
      final type = ph.at('type') ?? 'body', idx = ph.at('idx');
      for (final b in behind) {
        final all = b.path(['cSld', 'spTree'])?.kids('sp').where((s) => _place(s) != null).toList() ?? const <XmlElement>[];
        String kind(String? t) => switch (t) { 'ctrTitle' => 'title', 'subTitle' || 'obj' || null => 'body', _ => t };
        final m = all.where((s) => idx != null && _place(s)!.at('idx') == idx).firstOrNull ?? all.where((s) => kind(_place(s)!.at('type')) == kind(type)).firstOrNull;
        if (m != null) chain.add(m);
      }
    }
    (double, double, double, double)? box;
    int? fill;
    for (final s in chain) {
      box ??= _box(s.path(['spPr', 'xfrm']), identical(s, sp) ? at : (1, 0, 0));
      if (fill == null && s.path(['spPr', 'noFill']) == null) fill = _fill(s.kid('spPr'));
    }
    if (fill == null && sp.path(['spPr', 'noFill']) == null) fill = _color(sp.path(['style', 'fillRef']));
    if (box == null) return;
    final title = const {'title', 'ctrTitle'}.contains(ph?.at('type'));
    final paras = _paras(sp.kid('txBody'), [
      for (final s in chain) ?s.path(['txBody', 'lstStyle']),
      if (ph != null && behind.isNotEmpty) ?behind.last.path(['txStyles', title ? 'titleStyle' : 'bodyStyle']),
    ], title ? 40 : 18, _color(sp.path(['style', 'fontRef'])), listed: ph != null && !title);
    if (paras.every((p) => p.text.trim().isEmpty) && fill == null) return;
    final anchor = [for (final s in chain) ?s.path(['txBody', 'bodyPr'])?.at('anchor')].firstOrNull;
    out.add(SlideItem(box.$1, box.$2, box.$3, box.$4, paras: paras, fill: fill, middle: anchor == 'ctr' || (anchor == null && title)));
  }

  List<Para> _paras(XmlElement? body, List<XmlElement> lists, double usual, int? color, {bool listed = false}) {
    if (body == null) return const [];
    final shrink = (_num(body.path(['bodyPr', 'normAutofit'])?.at('fontScale')) ?? 100000) / 100000;
    final out = <Para>[];
    final numbers = List.filled(10, 0);
    for (final p in body.kids('p')) {
      final pr = p.kid('pPr'), level = (int.tryParse(pr?.at('lvl') ?? '') ?? 0).clamp(0, 8);
      final from = [?pr, for (final l in lists) ?l.kid('lvl${level + 1}pPr')];
      String? first(String? Function(XmlElement) f) => from.map(f).nonNulls.firstOrNull;
      final defaults = [for (final f in from) ?f.kid('defRPr')];
      final runs = <Run>[];
      for (final r in p.kids()) {
        if (r.name.local == 'br') runs.add(Run('\n'));
        if (r.name.local != 'r' && r.name.local != 'fld') continue;
        final looks = [?r.kid('rPr'), ...defaults];
        String? look(String n) => looks.map((l) => l.at(n)).nonNulls.firstOrNull;
        final sz = _num(look('sz'));
        runs.add(Run(r.kid('t')?.innerText ?? '',
            bold: look('b') == '1',
            italic: look('i') == '1',
            underline: (look('u') ?? 'none') != 'none',
            strike: (look('strike') ?? 'noStrike') != 'noStrike',
            size: (sz == null ? usual : sz / 100) * shrink,
            color: looks.map((l) => _color(l.kid('solidFill'))).nonNulls.firstOrNull ?? color));
      }
      var bullet = '';
      final mark = from.map((f) => f.kid('buNone') ?? f.kid('buAutoNum') ?? f.kid('buChar')).nonNulls.firstOrNull;
      if (runs.any((r) => r.text.trim().isNotEmpty)) {
        if (mark?.name.local == 'buAutoNum') {
          bullet = '${++numbers[level]}.';
        } else if (mark?.name.local == 'buChar' || (mark == null && listed)) {
          bullet = '•';
        }
      }
      numbers.fillRange(level + 1, 10, 0);
      out.add(Para(runs,
          align: switch (first((f) => f.at('algn'))) { 'ctr' => ParaAlign.center, 'r' => ParaAlign.end, 'just' || 'thaiDist' => ParaAlign.justify, _ => ParaAlign.start },
          indent: level * 18,
          bullet: bullet));
    }
    return out;
  }

  void _frame(XmlElement e, List<SlideItem> out, (double, double, double) at) {
    final box = _box(e.kid('xfrm'), at), t = e.path(['graphic', 'graphicData', 'tbl']);
    if (box == null || t == null) return;
    final widths = [for (final c in t.kid('tblGrid')?.kids('gridCol') ?? const <XmlElement>[]) _num(c.at('w')) ?? 0.0];
    final all = widths.fold(0.0, (a, b) => a + b);
    final rows = t.kids('tr').toList(), high = rows.fold(0.0, (a, r) => a + (_num(r.at('h')) ?? 0));
    if (all <= 0 || high <= 0) return;
    var y = box.$2;
    for (final r in rows) {
      final h = (_num(r.at('h')) ?? 0) / high * box.$4;
      var x = box.$1;
      for (final (i, c) in r.kids('tc').indexed) {
        final w = (widths.elementAtOrNull(i) ?? 0) / all * box.$3;
        if (c.at('hMerge') != '1' && c.at('vMerge') != '1') {
          final span = int.tryParse(c.at('gridSpan') ?? '') ?? 1;
          final wide = widths.skip(i).take(span).fold(0.0, (a, b) => a + b) / all * box.$3;
          out.add(SlideItem(x, y, wide, h, paras: _paras(c.kid('txBody'), const [], 18, null), fill: _fill(c.kid('tcPr')) ?? 0xF4F6F6));
        }
        x += w;
      }
      y += h;
    }
  }
}

// ---- OpenDocument (LibreOffice)

class _Odf {
  _Odf(this.z);
  final Zip z;
  final _styles = <String, XmlElement>{};
  final _numbered = <String>{};
  int _left = _mostBlocks;

  Office read(String ext) {
    final x = _xml(z, 'content.xml')!.rootElement;
    for (final root in [_xml(z, 'styles.xml')?.rootElement, x]) {
      for (final s in root?.deep('style') ?? const <XmlElement>[]) {
        _styles[s.at('name') ?? ''] = s;
      }
      for (final s in root?.deep('list-style') ?? const <XmlElement>[]) {
        for (final l in s.kids('list-level-style-number')) {
          // An empty format is a list without marks.
          if ((l.at('num-format') ?? '').isNotEmpty) _numbered.add('${s.at('name')} ${l.at('level')}');
        }
      }
    }
    final body = x.kid('body')!;
    if (ext == 'ods') {
      return Workbook([for (final t in (body.kid('spreadsheet')?.kids('table') ?? const <XmlElement>[]).take(_mostSheets)) _sheet(t)]);
    }
    if (ext == 'odp') {
      final pages = (body.kid('presentation')?.kids('page') ?? const <XmlElement>[]).take(_mostSlides).toList();
      final (w, h) = _pageSize(pages.firstOrNull?.at('master-page-name'));
      return Deck(w, h, [for (final s in pages) Slide(_page(s, w, h))]);
    }
    final out = <Block>[];
    _blocks(body.kid('text')!, out, 0);
    return TextDocument(out, cut: _left <= 0);
  }

  static double? _points(String? s) {
    final m = RegExp(r'^(-?[\d.]+)(cm|mm|in|pt|px)$').firstMatch(s ?? '');
    if (m == null) return null;
    return double.parse(m[1]!) * switch (m[2]) { 'cm' => 28.35, 'mm' => 2.835, 'in' => 72, 'px' => 0.75, _ => 1 };
  }

  String? _look(String? style, String group, String name, [int depth = 0]) {
    final s = _styles[style];
    if (s == null || depth > 12) return null;
    return s.kid(group)?.at(name) ?? _look(s.at('parent-style-name'), group, name, depth + 1);
  }

  Run _run(String t, List<String?> styles) {
    String? look(String n) => styles.reversed.map((s) => _look(s, 'text-properties', n)).nonNulls.firstOrNull;
    final c = _complex.hasMatch(t);
    return Run(t,
        bold: (c ? look('font-weight-complex') ?? look('font-weight') : look('font-weight')) == 'bold',
        italic: look('font-style') == 'italic',
        underline: (look('text-underline-style') ?? 'none') != 'none',
        strike: (look('text-line-through-style') ?? 'none') != 'none',
        size: _points(c ? look('font-size-complex') ?? look('font-size') : look('font-size')),
        color: _hex(look('color')?.replaceFirst('#', '')));
  }

  void _text(XmlElement p, List<String?> styles, List<Run> runs, List<Block> after) {
    for (final n in p.children) {
      if (n is XmlText) runs.add(_run(n.value.replaceAll(RegExp(r'\s+'), ' '), styles));
      if (n is! XmlElement) continue;
      switch (n.name.local) {
        case 's':
          runs.add(Run(' ' * (int.tryParse(n.at('c') ?? '') ?? 1).clamp(1, 200)));
        case 'tab':
          runs.add(Run('\t'));
        case 'line-break':
          runs.add(Run('\n'));
        case 'note' || 'annotation' || 'tracked-changes':
          break;
        case 'frame':
          _picture(n, after);
        default:
          _text(n, [...styles, n.at('style-name')], runs, after);
      }
    }
  }

  void _picture(XmlElement f, List<Block> out) {
    final name = f.kid('image')?.at('href');
    if (name != null && _drawable(name)) {
      final b = _image(z, name);
      if (b != null) out.add(Picture(b, width: _points(f.at('width'))));
    }
    final box = f.kid('text-box');
    if (box != null) _blocks(box, out, 0);
  }

  void _blocks(XmlElement parent, List<Block> out, int level, [String Function()? bullet, String? list]) {
    for (final e in parent.kids()) {
      if (_left <= 0) return;
      switch (e.name.local) {
        case 'p' || 'h':
          _left--;
          final style = e.at('style-name');
          final runs = <Run>[], after = <Block>[];
          _text(e, [style], runs, after);
          if (runs.isNotEmpty || after.isEmpty) {
            out.add(Para(runs,
                align: switch (_look(style, 'paragraph-properties', 'text-align')) { 'center' => ParaAlign.center, 'end' || 'right' => ParaAlign.end, 'justify' => ParaAlign.justify, _ => ParaAlign.start },
                indent: level > 0 ? level * 18 : max(0, _points(_look(style, 'paragraph-properties', 'margin-left')) ?? 0),
                bullet: bullet?.call() ?? '',
                heading: e.name.local == 'h' ? (int.tryParse(e.at('outline-level') ?? '') ?? 1) : 0));
          }
          bullet = null;
          out.addAll(after);
        case 'list':
          final style = e.at('style-name') ?? list;
          final counts = _numbered.contains('$style ${level + 1}');
          var n = 0;
          for (final i in e.kids('list-item')) {
            n = int.tryParse(i.at('start-value') ?? '') ?? n + 1;
            final mark = counts ? '$n.' : '•';
            _blocks(i, out, level + 1, () => mark, style);
          }
        case 'table':
          final rows = <List<GridCell>>[];
          for (final r in e.deep('table-row')) {
            if (_left <= 0) break;
            final cells = <GridCell>[];
            for (final c in r.kids()) {
              if (c.name.local != 'table-cell' && c.name.local != 'covered-table-cell') continue;
              if (c.name.local == 'covered-table-cell' && cells.isNotEmpty && cells.last.span > 1) continue;
              final inside = <Block>[];
              _blocks(c, inside, 0);
              cells.add(GridCell(inside, span: int.tryParse(c.at('number-columns-spanned') ?? '') ?? 1));
            }
            if (cells.isNotEmpty) rows.add(cells.take(GridCell.mostCells).toList());
          }
          if (rows.isNotEmpty) out.add(Grid(rows, const []));
        case 'section' || 'text-box' || 'index-body' || 'table-of-content':
          _blocks(e, out, level);
        case 'frame':
          _picture(e, out);
      }
    }
  }

  Sheet _sheet(XmlElement t) {
    final rows = <List<String>>[];
    for (final r in t.deep('table-row')) {
      if (rows.length >= _mostRows) break;
      final cells = <String>[];
      for (final c in r.kids()) {
        final text = c.kids('p').map((p) => p.innerText).join('\n');
        final n = int.tryParse(c.at('number-columns-repeated') ?? '') ?? 1;
        for (var i = 0; i < n && cells.length < _mostColumns; i++) {
          cells.add(text);
        }
      }
      while (cells.isNotEmpty && cells.last.isEmpty) {
        cells.removeLast();
      }
      final n = int.tryParse(r.at('number-rows-repeated') ?? '') ?? 1;
      for (var i = 0; i < n && rows.length < _mostRows; i++) {
        rows.add(cells);
      }
    }
    while (rows.isNotEmpty && rows.last.isEmpty) {
      rows.removeLast();
    }
    return Sheet(t.at('name') ?? '', rows, cut: rows.length >= _mostRows);
  }

  (double, double) _pageSize(String? master) {
    final x = _xml(z, 'styles.xml')?.rootElement;
    final layout = x?.deep('master-page').where((m) => m.at('name') == master).firstOrNull?.at('page-layout-name');
    final p = x?.deep('page-layout').where((l) => l.at('name') == layout).firstOrNull?.kid('page-layout-properties');
    return (_points(p?.at('page-width')) ?? 720, _points(p?.at('page-height')) ?? 405);
  }

  List<SlideItem> _page(XmlElement page, double w, double h) => [
        for (final f in page.kids())
          if (_item(f, w, h) case final SlideItem i) i
      ];

  SlideItem? _item(XmlElement f, double w, double h) {
    final blocks = <Block>[];
    f.name.local == 'frame' ? _picture(f, blocks) : _blocks(f, blocks, 0);
    if (blocks.isEmpty || f.at('width') == null) return null;
    double part(String n, double all) => (_points(f.at(n)) ?? 0) / all;
    final pic = blocks.whereType<Picture>().firstOrNull;
    final fill = _look(f.at('style-name'), 'graphic-properties', 'fill') == 'solid' ? _hex(_look(f.at('style-name'), 'graphic-properties', 'fill-color')?.replaceFirst('#', '')) : null;
    return SlideItem(part('x', w), part('y', h), part('width', w), part('height', h), paras: blocks.whereType<Para>().toList(), picture: pic?.bytes, fill: fill);
  }
}

// ---- older formats: the words only

String _thai(int c) => String.fromCharCode(c >= 0xA1 && c <= 0xFB ? c + 0xD60 : c);

TextDocument _rtf(Uint8List b) {
  final s = latin1.decode(b);
  final out = StringBuffer();
  final skip = <bool>[false];
  var page = 1252, after = 1, swallow = 0;
  const hidden = {'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'object', 'header', 'footer', 'headerl', 'headerr', 'footerl', 'footerr', 'listtable', 'listoverridetable', 'themedata', 'datastore', 'generator', 'fldinst', 'xmlnstbl', 'latentstyles', 'rsidtbl'};
  final word = RegExp(r'\\([a-zA-Z]+)(-?\d+)? ?');
  void put(String t) {
    if (swallow > 0) {
      swallow--;
    } else if (!skip.last) {
      out.write(t);
    }
  }

  for (var i = 0; i < s.length;) {
    final c = s[i];
    if (c == '{') {
      skip.add(skip.last);
      i++;
    } else if (c == '}') {
      if (skip.length > 1) skip.removeLast();
      i++;
    } else if (c != r'\') {
      if (c != '\r' && c != '\n') put(c);
      i++;
    } else if (i + 3 < s.length && s[i + 1] == "'") {
      final n = int.tryParse(s.substring(i + 2, i + 4), radix: 16) ?? 63;
      put(page == 874 ? _thai(n) : String.fromCharCode(n));
      i += 4;
    } else if (word.matchAsPrefix(s, i) case final m?) {
      final n = int.tryParse(m[2] ?? '');
      switch (m[1]) {
        case 'par' || 'line' || 'row' || 'sect' || 'page':
          put('\n');
        case 'tab' || 'cell':
          put('\t');
        case 'ansicpg':
          page = n ?? page;
        case 'lang' when n == 1054 && page == 1252:
          page = 874;
        case 'uc':
          after = n ?? 1;
        case 'u':
          put(String.fromCharCode((n ?? 63) & 0xFFFF));
          swallow = after;
        case 'bin':
          i += n ?? 0;
        case final w when hidden.contains(w):
          skip.last = true;
      }
      i = m.end + (m[1] == 'bin' ? n ?? 0 : 0);
    } else {
      if (i + 1 < s.length) {
        if (s[i + 1] == '*') skip.last = true;
        if (r'\{}'.contains(s[i + 1])) put(s[i + 1]);
        if (s[i + 1] == '~') put('\u00A0');
      }
      i += 2;
    }
  }
  return _words('$out');
}

TextDocument _words(String s) {
  final lines = s.split('\n');
  return TextDocument([for (final l in lines.take(_mostBlocks)) Para([Run(l)])], cut: lines.length > _mostBlocks, plain: true);
}

/// Word 97 to 2003: a small file system in a file, with a table that tells
/// where each piece of the text lies.
TextDocument _doc(Uint8List b) {
  final d = ByteData.sublistView(b);
  int u16(int o) => d.getUint16(o, Endian.little);
  int u32(int o) => d.getUint32(o, Endian.little);
  if (b.length < 1536 || u32(0) != 0xE011CFD0) throw const FormatException('Not a Word document');
  final size = 1 << u16(30);
  int at(int sector) => (sector + 1) * size;
  final fat = <int>[];
  void table(int sector) {
    if (sector < 0xFFFFFFFA) {
      for (var i = 0; i < size; i += 4) {
        fat.add(u32(at(sector) + i));
      }
    }
  }

  for (var i = 0; i < 109; i++) {
    table(u32(76 + i * 4));
  }
  for (var x = u32(68), n = 0; x < 0xFFFFFFFA && n < 1000; n++) {
    for (var i = 0; i < size - 4; i += 4) {
      table(u32(at(x) + i));
    }
    x = u32(at(x) + size - 4);
  }
  Uint8List chain(int first) {
    final out = BytesBuilder(copy: false);
    for (var x = first, n = 0; x < fat.length && n <= fat.length; x = fat[x], n++) {
      out.add(Uint8List.sublistView(b, at(x), min(at(x) + size, b.length)));
    }
    return out.takeBytes();
  }

  final dir = chain(u32(48)), dd = ByteData.sublistView(dir);
  Uint8List? small, smallFat;
  Uint8List? stream(String want) {
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final n = dd.getUint16(o + 64, Endian.little);
      if (n < 2 || n > 64) continue;
      final name = String.fromCharCodes([for (var i = 0; i < n - 2; i += 2) dd.getUint16(o + i, Endian.little)]);
      if (name != want) continue;
      final first = dd.getUint32(o + 116, Endian.little), length = dd.getUint32(o + 120, Endian.little);
      if (length >= u32(56)) {
        final c = chain(first);
        return Uint8List.sublistView(c, 0, min(length, c.length));
      }
      // Short streams share sectors.
      small ??= chain(dd.getUint32(116, Endian.little));
      smallFat ??= chain(u32(60));
      final f = ByteData.sublistView(smallFat!);
      final out = BytesBuilder();
      for (var x = first, k = 0; x * 4 < f.lengthInBytes && k < 100000; x = f.getUint32(x * 4, Endian.little), k++) {
        out.add(Uint8List.sublistView(small!, x * 64, min(x * 64 + 64, small!.length)));
      }
      final c = out.takeBytes();
      return Uint8List.sublistView(c, 0, min(length, c.length));
    }
    return null;
  }

  final main = stream('WordDocument')!, m = ByteData.sublistView(main);
  final flags = m.getUint16(10, Endian.little);
  if (flags & 0x100 != 0) throw const FormatException('Protected');
  final tables = stream(flags & 0x200 != 0 ? '1Table' : '0Table')!, t = ByteData.sublistView(tables);
  final length = m.getInt32(0x4C, Endian.little);
  var o = m.getUint32(0x1A2, Endian.little);
  while (tables[o] == 1) {
    o += 3 + t.getUint16(o + 1, Endian.little);
  }
  if (tables[o] != 2) throw const FormatException('No text');
  final n = (t.getUint32(o + 1, Endian.little) - 4) ~/ 12;
  o += 5;
  final out = StringBuffer();
  for (var i = 0; i < n; i++) {
    final from = t.getUint32(o + i * 4, Endian.little), to = min(t.getUint32(o + i * 4 + 4, Endian.little), length);
    if (from >= to) break;
    final where = t.getUint32(o + (n + 1) * 4 + i * 8 + 2, Endian.little);
    final narrow = where & 0x40000000 != 0, start = narrow ? (where & 0x3FFFFFFF) ~/ 2 : where;
    for (var k = 0; k < to - from; k++) {
      out.writeCharCode(narrow ? main[start + k] : m.getUint16(start + k * 2, Endian.little));
    }
  }
  // Fields keep their instruction (13…14) before the text they show (14…15).
  final s = '$out'
      .replaceAll(RegExp('\x13[^\x13\x14\x15]*\x14'), '')
      .replaceAll(RegExp('\x13[^\x15]*\x15'), '')
      .replaceAll('\x07', '\t')
      .replaceAll(RegExp('[\r\x0B\x0C]'), '\n')
      .replaceAll(RegExp('[\x00-\x08\x0E-\x1F]'), '');
  return _words(s);
}
