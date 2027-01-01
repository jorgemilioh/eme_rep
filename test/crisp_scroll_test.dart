import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/crisp_scroll.dart';

void main() {
  /// Lo lejos que está de un píxel entero la fila que se ve arriba.
  double blur(WidgetTester tester) {
    final ratio = tester.view.devicePixelRatio;
    final y = tester.getTopLeft(find.byType(Text).first).dy * ratio;
    return (y - y.roundToDouble()).abs();
  }

  Future<ScrollController> pump(
    WidgetTester tester, {
    required double ratio,
    required bool crisp,
  }) async {
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final slivers = [
      // Un título que no mide un número entero de píxeles.
      if (crisp) const SliverToBoxAdapter(child: SizedBox(height: 37.3)),
      SliverFixedExtentList.builder(
        itemExtent: 60,
        itemCount: 500,
        itemBuilder: (_, i) => Text('$i'),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: crisp
            ? CrispScrollView(controller: scroll, slivers: slivers)
            : CustomScrollView(controller: scroll, slivers: slivers),
      ),
    );
    return scroll;
  }

  testWidgets('las filas caen siempre en píxeles enteros', (tester) async {
    for (final ratio in [1.0, 2.0, 2.75, 3.0]) {
      final scroll = await pump(tester, ratio: ratio, crisp: true);
      for (final at in [0.0, 10.3, 333.37, 4999.81, 10000.123]) {
        scroll.jumpTo(at);
        await tester.pump();
        expect(blur(tester), lessThan(.001), reason: 'a $at, con $ratio');
        // El dedo sigue donde estaba.
        expect(scroll.offset, at);
      }
    }
    // Sin esto no pasa.
    final scroll = await pump(tester, ratio: 2, crisp: false);
    scroll.jumpTo(10.3);
    await tester.pump();
    expect(blur(tester), greaterThan(.1));
  });

  testWidgets('también mientras se desliza, y llega hasta el final', (
    tester,
  ) async {
    final scroll = await pump(tester, ratio: 2, crisp: true);
    await tester.fling(
      find.byType(CrispScrollView),
      const Offset(0, -300),
      4000,
    );
    var moved = 0;
    for (var i = 0; i < 120; i++) {
      final before = scroll.offset;
      await tester.pump(const Duration(milliseconds: 11));
      if (scroll.offset != before) moved++;
      expect(blur(tester), lessThan(.001));
    }
    expect(moved, greaterThan(20));
    expect(
      tester.renderObject<RenderViewport>(find.byType(Viewport)).offset.pixels %
          .5,
      0,
    );
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('499'), findsOneWidget);
  });
}
