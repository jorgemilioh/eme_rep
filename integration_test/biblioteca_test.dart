// Recorre la biblioteca con música real, en ventana ancha y estrecha.
// flutter test integration_test/biblioteca_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('biblioteca de principio a fin', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.until(() => w.shows('Elegir carpeta'), 'pantalla sin carpeta');
    await w.shot('0-sin-carpeta');

    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    expect(w.model.count, await w.library.count(filter: allTracks));
    await w.shot('1-canciones');

    // Suena la que se toca y siguen las demás.
    await tester.tap(find.byType(TrackRow).first);
    await w.until(() => w.player.playing, 'que suene');
    final first = w.player.current!;
    await tester.tap(find.byTooltip('Siguiente'));
    await w.until(() => w.player.current!.id != first.id, 'la siguiente');
    Finder inMini(Finder f) =>
        find.descendant(of: find.byType(MiniPlayer), matching: f);
    expect(inMini(find.text(w.player.current!.title)), findsOneWidget);
    await w.shot('2-sonando');
    await tester.tap(find.byTooltip('Pausar'));
    await w.until(() => !w.player.playing, 'la pausa');
    expect(inMini(find.byTooltip('Reproducir')), findsOneWidget);

    await w.go(Section.albums);
    await w.until(() => w.shows('Álbumes'), 'álbumes');
    await w.shot('3-albumes');
    final album = (await w.library.albums()).first;
    await w.tapText(album.title);
    await w.until(() => w.shows('Reproducir'), 'el álbum');
    expect(find.byType(TrackSliver), findsOneWidget);
    await w.shot('4-album');

    // El botón atrás del móvil vuelve a la lista, no sale de la app.
    await tester.binding.handlePopRoute();
    await w.until(() => !w.shows('Reproducir'), 'volver');
    expect(w.shows('Álbumes'), isTrue);

    await w.go(Section.artists);
    await w.until(() => w.shows('Artistas'), 'artistas');
    await w.shot('5-artistas');
    await w.go(Section.folders);
    await w.until(() => w.shows('Carpetas'), 'carpetas');
    await w.shot('6-carpetas');

    await w.tap(find.byTooltip('Buscar'));
    await tester.enterText(find.byType(TextField), 'nandu');
    await w.until(() => find.byType(TrackRow).evaluate().length == 5, 'cinco');
    await w.shot('7-buscar');
    await tester.enterText(find.byType(TextField), 'zzzz');
    await w.until(() => w.shows('Nada con «zzzz»'), 'sin resultados');
    await tester.binding.handlePopRoute();
    await w.until(() => w.shows('Carpetas'), 'volver de buscar');

    // Letra grande y móvil estrecho: nada se sale (un desborde hace fallar la prueba).
    await w.size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    for (final s in Section.bar) {
      await w.go(s);
    }
    await w.go(Section.songs);
    await w.shot('8-estrecho');
    tester.platformDispatcher.clearTextScaleFactorTestValue();

    await w.size(1280, 720);
    for (final s in [Section.songs, Section.albums, Section.folders]) {
      await w.tap(find.text(s.label).first);
      await w.shot('9-ancha-${s.name}');
    }
    await w.tap(find.text(Section.albums.label).first);
    await w.tapText(album.title);
    await w.until(() => w.shows('Reproducir'), 'el álbum');
    await w.shot('9-ancha-album');

    // Quitar la carpeta vuelve al principio.
    await w.model.removeFolder(w.model.roots.single);
    await w.until(() => w.shows('Elegir carpeta'), 'volver a elegir');
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 90)));
}
