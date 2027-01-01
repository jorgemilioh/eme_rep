// El volumen, el plegado de la tarjeta y la cabecera que se queda arriba.
// flutter test integration_test/volumen_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/crisp_scroll.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/player_sheet.dart';
import 'package:reproductor/player/skins/player_skin.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('volumen, plegado y búsqueda a mano', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    await w.tap(find.byType(TrackRow).at(1));
    await w.until(() => w.player.playing, 'que suene');
    Future<void> rest() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // La lupa sigue ahí al bajar por la lista, y funciona.
    await tester.drag(find.byType(CrispScrollView), const Offset(0, -900));
    await rest();
    expect(tester.getTopLeft(find.byTooltip('Buscar')).dy, lessThan(30));
    await w.shot('v-0-cabecera');
    await w.tap(find.byTooltip('Buscar'));
    await rest();
    expect(find.byType(TextField), findsOneWidget);
    await tester.binding.handlePopRoute();
    await rest();
    // Y con letra muy grande no se sale nada.
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await w.size(320, 568);
    await w.shot('v-1-cabecera-grande');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await w.size(390, 844);

    final sheet = tester.state<PlayerSheetState>(find.byType(PlayerSheet));
    // El redondeo que se pinta de verdad, no el que se pide.
    double radius() {
      final card = tester.widget<PhysicalShape>(
        find
            .descendant(
              of: find.byType(PlayerSheet),
              matching: find.byType(PhysicalShape),
            )
            .first,
      );
      final shape = (card.clipper as ShapeBorderClipper).shape;
      final corners = (shape as RoundedRectangleBorder).borderRadius;
      return corners.resolve(TextDirection.ltr).topLeft.x;
    }

    // Al recogerse llega ya redonda, no un instante después.
    await w.tap(find.byType(MiniPlayer));
    await rest();
    expect(radius(), 0);
    await tester.dragFrom(const Offset(80, 300), const Offset(0, 500));
    var frames = 0;
    while (sheet.covering) {
      await tester.pump(const Duration(milliseconds: 16));
      if (++frames == 12) await w.shot('v-2-plegando', still: true);
      if (frames > 300) fail('no se recoge');
    }
    expect(radius(), MiniPlayer.radius);
    await rest();

    // El dedo por la derecha de la carátula cambia el volumen, y no recoge el reproductor.
    await w.volume.set(.5);
    await w.tap(find.byType(MiniPlayer));
    await rest();
    for (final skin in PlayerSkin.all) {
      await skin.choose(w.settings);
      await rest();
      await w.volume.set(.5);
      final g = await tester.startGesture(const Offset(320, 330));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await w.shot('v-3-gesto-${skin.id}', still: true);
      await g.up();
      await rest();
      expect(w.volume.level, inInclusiveRange(.75, .87), reason: skin.id);
      expect(w.heard, w.volume.level);
      await tester.dragFrom(const Offset(320, 200), const Offset(0, 160));
      await rest();
      expect(w.volume.level, lessThan(.5), reason: skin.id);
      expect(sheet.covering, isTrue);
      expect(find.byType(MiniPlayer), findsNothing);
    }
    await PlayerSkin.all.first.choose(w.settings);
    await rest();
    // Por la izquierda se recoge como siempre, y de lado cambia de canción.
    final level = w.volume.level;
    final at = w.player.queue.at;
    await tester.dragFrom(const Offset(320, 250), const Offset(-220, 0));
    await w.until(() => w.player.queue.at == at + 1, 'la siguiente');
    await tester.dragFrom(const Offset(80, 300), const Offset(0, 500));
    await rest();
    expect(sheet.covering, isFalse);
    expect(w.volume.level, level);

    // Control propio en todos los tamaños de ventana.
    for (final (name, width, height) in [
      ('mini', 1000.0, 700.0),
      ('panel', 1280.0, 720.0),
      ('panel-bajo', 1280.0, 500.0),
    ]) {
      await w.size(width, height);
      await rest();
      await w.shot('v-4-$name');
    }
    await w.size(1280, 720);
    await rest();
    final bar = find.byTooltip('Silenciar');
    await w.tap(bar);
    expect(w.heard, 0);
    await w.tap(find.byTooltip('Activar sonido'));
    expect(w.heard, level);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    final over = tester.getCenter(bar);
    await tester.sendEventToBinding(mouse.hover(over));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
    await tester.pump();
    expect(w.heard, closeTo(level + .05, .001));

    await w.size(1000, 700);
    await rest();
    await w.tap(find.byTooltip('Volumen'));
    await w.shot('v-5-mini-abierto');
    await tester.tapAt(tester.getCenter(find.byType(Slider).last));
    await rest();
    expect(w.heard, closeTo(.5, .03));
    await tester.tapAt(const Offset(500, 200));
    await rest();
    await w.press(LogicalKeyboardKey.escape);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await w.press(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    final last = w.volume.level;
    expect(last, closeTo(.55, .03));

    for (final (name, width, height) in [
      ('grande', 1280.0, 720.0),
      ('grande-estrecho', 320.0, 568.0),
    ]) {
      await w.size(width, height);
      sheet.open();
      await rest();
      await w.shot('v-6-$name');
    }

    // Se recuerda al cerrar y abrir.
    await w.close();
    await w.open();
    expect(w.heard, closeTo(last, .001));
    await w.engine.setVolume(.3);
    // ignore: invalid_use_of_visible_for_testing_member
    expect(w.engine.player.state.settings.volume, closeTo(30, .1));
    await w.engine.setVolume(0);
    await w.show();
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 150)));
}
