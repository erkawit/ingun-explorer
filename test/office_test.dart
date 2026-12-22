import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/core/office.dart';
import 'package:ingun_explorer/ui/preview.dart' show decodeText;

Office read(String ext) => readOffice(File('test/data/a.$ext').readAsBytesSync(), ext, decodeText);
Iterable<String> words(List<Block> l) => l.expand((b) => switch (b) {
      final Para p => [p.text],
      final Grid g => g.rows.expand((r) => r.expand((c) => words(c.blocks))),
      Picture() => ['<picture>'],
    });

void main() {
  for (final ext in ['docx', 'odt']) {
    test('$ext keeps text, looks, lists, tables and pictures', () {
      final d = read(ext) as TextDocument;
      final all = words(d.blocks).join('|');
      for (final w in ['รายงานการประชุม', 'ข้อ 1 Overview', 'ข้อความ ตัวหนา and red italic', 'กระดาษ A4', '1,250.00', '<picture>', 'จบเอกสาร']) {
        expect(all, contains(w));
      }
      final paras = d.blocks.whereType<Para>().toList();
      Para p(String t) => paras.firstWhere((x) => x.text.contains(t));
      expect(p('ตัวหนา').runs.firstWhere((r) => r.text == 'ตัวหนา').bold, true);
      expect(p('ตัวหนา').runs.firstWhere((r) => r.text == 'red italic').color, 0xCC0000);
      expect(p('ตัวหนา').runs.first.bold, false);
      expect(p('กึ่งกลาง').align, ParaAlign.center);
      expect(p('หนึ่ง').bullet, '•');
      expect(p('Overview').heading, 1);
      expect(p('ลำดับสอง').bullet, '2.');
      final g = d.blocks.whereType<Grid>().single;
      expect(g.rows.length, 3);
      expect(g.rows.last.first.span, 2);
    });
  }

  for (final ext in ['doc', 'rtf']) {
    test('$ext gives its words', () {
      final d = read(ext) as TextDocument;
      final all = words(d.blocks).join('\n');
      expect(d.plain, true);
      for (final w in ['รายงานการประชุม', 'ข้อความ ตัวหนา and red italic', 'กระดาษ A4', 'จบเอกสาร']) {
        expect(all, contains(w));
      }
      expect(all, isNot(contains('Times New Roman')));
    });
  }

  for (final ext in ['xlsx', 'ods']) {
    test('$ext shows cells the way they look', () {
      final s = (read(ext) as Workbook).sheets;
      expect([for (final x in s) x.name], ['งบประมาณ', 'ว่าง']);
      expect(s[0].rows[0], ['วันที่', 'รายการ', 'จำนวน', 'ราคา', 'ส่วนลด']);
      if (ext == 'xlsx') {
        expect(s[0].rows[1], ['2026-12-14', 'กระดาษ', '10', '1,250.50', '15%']);
        expect(s[0].rows[2][0], startsWith('2026-01-05 13:30'));
      }
      expect(s[0].rows[3][3], contains('14'));
      expect(s[1].rows[2], ['', '', 'มุม']);
    });
  }

  for (final ext in ['pptx', 'odp']) {
    test('$ext places text and pictures', () {
      final d = read(ext) as Deck;
      expect(d.slides.length, 2);
      final first = d.slides[0].items.expand((i) => i.paras).map((p) => p.text);
      expect(first, containsAll(['แผนงานปี 2570', 'IngUn Explorer']));
      final box = d.slides[1].items.firstWhere((i) => i.paras.any((p) => p.text == 'กล่องสี'));
      if (ext == 'pptx') expect(box.x, closeTo(0.6, 0.03));
      if (ext == 'pptx') expect(box.fill, 0x0F766E);
      expect(d.slides[1].items.any((i) => i.picture != null), true);
      expect(d.slides[1].items.expand((i) => i.paras).map((p) => p.text), containsAll(['ข้อแรก', 'ข้อย่อย']));
    });
  }

  test('csv with quotes and semicolons', () {
    Sheet s(String t) => (readOffice(Uint8List.fromList(t.codeUnits), 'csv', decodeText) as Workbook).sheets.single;
    expect(s('a,"b, ""c""\nd",e\r\n1,2,3').rows, [['a', 'b, "c"\nd', 'e'], ['1', '2', '3']]);
    expect(s('a;1,5;b').rows.single, ['a', '1,5', 'b']);
  });

  test('number formats', () {
    expect(showNumber('0.30000000000000004', ''), '0.3');
    expect(showNumber('1234567.891', '#,##0.00'), '1,234,567.89');
    expect(showNumber('46370', '[\$-107041E]d mmm yyyy'), '2026-12-14');
    expect(showNumber('5', 'General "d"'), '5');
  });

  test('damaged files end in an error, not a hang', () {
    for (final ext in ['docx', 'xlsx', 'pptx', 'doc', 'odt']) {
      final b = File('test/data/a.$ext').readAsBytesSync();
      for (final cut in [0, 10, b.length ~/ 3, b.length - 30]) {
        try {
          readOffice(Uint8List.sublistView(b, 0, cut), ext, decodeText);
        } catch (_) {}
      }
    }
  });

  group('documents made to eat memory', () {
    Uint8List docx(String body, [Map<String, List<int>> more = const {}]) => zip({
          'word/document.xml': utf8.encode('<w:document xmlns:w="w" xmlns:a="a" xmlns:r="r"><w:body>$body</w:body></w:document>'),
          ...more,
        });
    Office open(Uint8List b) => readOffice(b, 'docx', utf8.decode);

    test('one picture used many times is unpacked once', () {
      final d = open(docx(
          '<w:p><w:r>${'<w:drawing><a:blip r:embed="i"/></w:drawing>' * 400}</w:r></w:p>',
          {
            'word/_rels/document.xml.rels': utf8.encode('<Relationships><Relationship Id="i" Target="media/a.png"/></Relationships>'),
            'word/media/a.png': Uint8List(20 << 20),
          })) as TextDocument;
      expect(d.blocks.whereType<Picture>().map((p) => identityHashCode(p.bytes)).toSet(), hasLength(1));
    });
    test('huge text is refused', () => expect(() => open(docx('<w:p/>' * (4 << 20))), throwsFormatException));
    test('a cell cannot span millions of columns', () {
      final d = open(docx('<w:tbl><w:tr><w:tc><w:tcPr><w:gridSpan w:val="20000000"/></w:tcPr><w:p/></w:tc></w:tr></w:tbl>')) as TextDocument;
      expect(d.blocks.whereType<Grid>().single.rows.single.single.span, GridCell.mostCells);
    });
  });
}

/// Just enough of an archive for our reader.
Uint8List zip(Map<String, List<int>> files) {
  final out = BytesBuilder(), index = BytesBuilder();
  List<int> n(int v, int size) => [for (var i = 0; i < size; i++) v >> (8 * i) & 255];
  for (final MapEntry(key: name, value: data) in files.entries) {
    final packed = ZLibEncoder(raw: true).convert(data), at = out.length;
    out
      ..add([...n(0x04034b50, 4), ...n(0, 22), ...n(name.length, 2), ...n(0, 2), ...name.codeUnits])
      ..add(packed);
    index.add([
      ...n(0x02014b50, 4), ...n(0, 6), ...n(8, 2), ...n(0, 8), ...n(packed.length, 4), ...n(data.length, 4), ...n(name.length, 2),
      ...n(0, 12), ...n(at, 4), ...name.codeUnits,
    ]);
  }
  final start = out.length;
  return (out..add([...index.toBytes(), ...n(0x06054b50, 4), ...n(0, 4), ...n(files.length, 2), ...n(files.length, 2), ...n(index.length, 4), ...n(start, 4), 0, 0])).toBytes();
}
