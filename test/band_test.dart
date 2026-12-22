import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ingun_explorer/ui/band.dart';

void main() {
  test('a rectangle finds the rows it touches', () {
    expect(rowsIn(const Rect.fromLTRB(5, 35, 50, 95), 32, 10), [1, 2]);
    expect(rowsIn(const Rect.fromLTRB(5, -20, 50, 900), 32, 3), [0, 1, 2]);
    expect(rowsIn(const Rect.fromLTRB(5, 200, 50, 900), 32, 3), isEmpty);
  });

  testWidgets('a rectangle finds the tiles where the grid really puts them', (t) async {
    const layout = SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 124, mainAxisExtent: 130, crossAxisSpacing: 4, mainAxisSpacing: 4);
    for (final width in [300.0, 517.0, 800.0]) {
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: GridView.builder(padding: const EdgeInsets.all(8), gridDelegate: layout, itemCount: 11, itemBuilder: (_, i) => SizedBox(key: ValueKey(i))),
          ),
        ),
      ));
      for (var i = 0; i < 11; i++) {
        final f = find.byKey(ValueKey(i));
        if (f.evaluate().isEmpty) continue;
        expect(tilesIn(t.getRect(f).deflate(1), layout, 8, width, 11), [i], reason: 'tile $i at width $width');
      }
    }
  });
}
