// Los cuatro reproductores, sus controles y el selector.
// flutter test integration_test/estilos_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/player_sheet.dart';
import 'package:reproductor/player/queue_list.dart';
import 'package:reproductor/player/skins/player_skin.dart';
import 'package:reproductor/player/skins/skin_picker.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('se eligen, funcionan y caben', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    await w.tap(find.byType(TrackRow).at(3));
    await w.until(() => w.player.playing, 'que suene');

    // Un fotograma para arrancar la animación y los demás para acabarla.
    Future<void> rest() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 100));
    }

    PlayerSkin skin() => PlayerSkin.of(w.settings);
    await w.tap(find.byType(MiniPlayer));
    await rest();
    expect(skin().id, 'caratula');

    // El selector enseña los de verdad: se desliza, se toca y se usa.
    await w.tap(find.byTooltip('Cambiar de reproductor'));
    await w.shot('s-0-selector');
    await tester.drag(find.byType(PageView), const Offset(-250, 0));
    await rest();
    expect(find.text('Usar Póster'), findsOneWidget);
    await w.press(LogicalKeyboardKey.arrowRight);
    await rest();
    await w.shot('s-0-selector-vinilo');
    await w.tapText('Usar Vinilo');
    await rest();
    expect(find.byType(SkinPicker), findsNothing);
    expect(skin().id, 'vinilo');

    // Cada uno cabe en todos los tamaños, y sus botones hacen lo que dicen.
    for (final s in PlayerSkin.all) {
      await s.choose(w.settings);
      for (final (name, width, height, scale) in [
        ('movil', 390.0, 844.0, 1.0),
        ('estrecho', 320.0, 568.0, 1.6),
        ('tumbado', 740.0, 360.0, 1.0),
        ('ventana', 1280.0, 720.0, 1.0),
      ]) {
        await w.size(width, height);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pump(const Duration(milliseconds: 500));
        await w.shot('s-${s.id}-$name');
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await w.size(390, 844);
      await rest();

      final at = w.player.queue.at;
      await w.tap(find.byTooltip('Siguiente').last);
      await w.until(() => w.player.queue.at == at + 1, '${s.id}: siguiente');
      await w.tap(find.byTooltip('Anterior').last);
      await w.until(() => w.player.queue.at == at, '${s.id}: anterior');
      await w.tap(find.byTooltip('Pausar').last);
      await w.until(() => !w.player.playing, '${s.id}: pausa');
      await rest();
      await w.shot('s-${s.id}-pausa');
      await w.tap(find.byTooltip('Cola').last);
      await rest();
      expect(find.byType(QueueList), findsOneWidget, reason: s.id);
      await tester.binding.handlePopRoute();
      await rest();
      await w.tap(find.byTooltip('Reproducir').last);
      await w.until(() => w.player.playing, '${s.id}: seguir');
    }

    // Un cuarto de vuelta a la rueda son 15 segundos, y no recoge el reproductor.
    final song = w.player.queue.entries.indexWhere(
      (e) => e.track.durationMs > 40000,
    );
    await w.player.jump(song);
    await w.until(() => w.player.total.inSeconds > 40, 'la canción larga');
    await w.player.engine.pause();
    await w.player.seek(const Duration(seconds: 5));
    await rest();
    final center = tester.getCenter(find.byTooltip('Reproducir').last);
    Offset on(double angle) => center + Offset.fromDirection(angle, 125);
    final finger = await tester.startGesture(on(-pi / 4));
    for (var i = 1; i <= 20; i++) {
      await finger.moveTo(on(-pi / 4 + pi / 2 * i / 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await w.shot('s-rueda-girando');
    await finger.up();
    await rest();
    expect(
      w.player.position.value.inMilliseconds,
      closeTo(20000, 300),
      reason: 'la rueda',
    );
    expect(
      tester.state<PlayerSheetState>(find.byType(PlayerSheet)).covering,
      isTrue,
    );

    // Se recuerda al cerrar y abrir.
    await w.close();
    await w.open();
    expect(skin().id, 'clasico');
    await w.show();
    await w.until(() => find.byType(MiniPlayer).evaluate().isNotEmpty, 'mini');

    // Todos vuelven bien al mini reproductor, y en ventana ancha el selector cabe.
    await PlayerSkin.all.firstWhere((s) => s.id == 'vinilo').choose(w.settings);
    await tester.tap(find.byType(MiniPlayer), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await w.shot('s-vinilo-a-medias', still: true);
    await rest();
    await w.size(1280, 720);
    await w.tap(find.byTooltip('Cambiar de reproductor'));
    await rest();
    await w.shot('s-0-selector-ancho');
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    expect(find.byType(SkinPicker), findsNothing);
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 150)));
}
