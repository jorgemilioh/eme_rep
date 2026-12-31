// El reproductor que se expande, el panel ancho y sus gestos.
// flutter test integration_test/reproductor_grande_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/now_playing.dart';
import 'package:reproductor/player/player_sheet.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('se expande, se recoge y cabe', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    await w.tap(find.byType(TrackRow).at(1));
    await w.until(() => w.player.playing, 'que suene');

    bool open() =>
        tester.state<PlayerSheetState>(find.byType(PlayerSheet)).covering;
    Future<void> rest() => tester.pump(const Duration(milliseconds: 900));

    // Tocar abre; a medio camino también se ve bien.
    await tester.tap(find.byType(MiniPlayer), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await w.shot('p-0-a-medias', still: true);
    await rest();
    await rest();
    expect(open(), isTrue);
    expect(find.byType(MiniPlayer), findsNothing);
    await w.shot('p-1-movil');

    // Un tirón corto vuelve a su sitio; uno largo lo recoge.
    final middle = tester.getCenter(find.byType(PlayerSheet));
    await tester.dragFrom(middle, const Offset(0, 120));
    await rest();
    expect(find.byType(MiniPlayer), findsNothing);
    await tester.dragFrom(middle, const Offset(0, 500));
    await rest();
    await rest();
    expect(open(), isFalse);

    // Desde abajo, un gesto rápido basta. El botón atrás lo recoge y no toca la biblioteca.
    await w.go(Section.albums);
    await w.tapText((await w.library.albums()).first.title);
    await tester.fling(
      find.byType(MiniPlayer),
      const Offset(0, -80),
      1500,
      warnIfMissed: false,
    );
    await rest();
    await rest();
    expect(open(), isTrue);
    await tester.binding.handlePopRoute();
    await rest();
    await rest();
    expect(open(), isFalse);
    expect(w.shows('Reproducir'), isTrue);
    await tester.binding.handlePopRoute();
    await rest();
    expect(w.shows('Álbumes'), isTrue);

    // Deslizar la carátula cambia de canción.
    await w.tap(find.byType(MiniPlayer));
    await rest();
    final before = w.player.queue.at;
    await tester.dragFrom(const Offset(195, 250), const Offset(-220, 0));
    await w.until(() => w.player.queue.at == before + 1, 'la siguiente');
    await w.tap(find.byTooltip('Pausar'));
    await rest();
    await w.shot('p-2-pausa');
    await w.tap(find.byTooltip('Reproducir'));

    // Cabe en todos los tamaños, también con letra grande.
    for (final (name, width, height) in [
      ('estrecho', 320.0, 568.0),
      ('tumbado', 740.0, 360.0),
      ('tableta', 800.0, 1200.0),
      ('mediana', 1000.0, 640.0),
    ]) {
      await w.size(width, height);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pump(const Duration(milliseconds: 400));
      await w.shot('p-3-$name');
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pump();
    }
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    await rest();
    expect(open(), isFalse);

    // En ventana ancha hay panel, y desde él se amplía.
    await w.size(1280, 720);
    await rest();
    expect(find.byType(NowPanel), findsOneWidget);
    expect(find.byType(MiniPlayer), findsNothing);
    await w.shot('p-4-panel');
    await tester.tap(find.byTooltip('Ampliar reproductor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await w.shot('p-5-ampliando', still: true);
    await rest();
    await rest();
    await w.shot('p-6-ancho');
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    await rest();
    expect(open(), isFalse);
    await w.size(1100, 480);
    await w.shot('p-7-panel-bajo');

    // Con menos movimiento, abre de golpe.
    await w.size(390, 844);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pump();
    await tester.tap(find.byType(MiniPlayer), warnIfMissed: false);
    await tester.pump();
    await tester.pump();
    expect(find.byType(MiniPlayer), findsNothing);
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 100)));
}
