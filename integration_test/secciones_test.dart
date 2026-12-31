// Pasar de una sección a otra con el dedo, y la oferta de acceso a los archivos.
// flutter test integration_test/secciones_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/section_bar.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/sections.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('las secciones se deslizan', (tester) async {
    final w = await Walk.start(tester);
    w.files.optional = true;
    w.files.has = false;
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    Future<void> rest() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Finder title(Section s) => find.descendant(
      of: find.byType(PageTitle),
      matching: find.text(s.label),
    );
    Future<void> swipe(double dx, {double y = 400}) async {
      await tester.timedDragFrom(
        Offset(dx < 0 ? 330 : 60, y),
        Offset(dx, 0),
        const Duration(milliseconds: 200),
      );
      await rest();
    }

    // Sin carpeta de temas no se pide nada: se elige en Ajustes, si se quiere.
    await rest();
    expect(find.byType(AlertDialog), findsNothing);

    // Dónde está el marcador de la barra, en píxeles.
    Rect marker() {
      final box = find.descendant(
        of: find.byType(SectionBar),
        matching: find.byWidgetPredicate(
          (x) => x is ClipRRect && x.clipper != null,
        ),
      );
      final clip = tester.widget<ClipRRect>(box).clipper!;
      return clip.getClip(tester.getSize(box)).outerRect;
    }

    final home = marker();
    expect(home.left, 0);

    // La página sigue al dedo, y el marcador con ella; soltada a medias, vuelve.
    final finger = await tester.startGesture(const Offset(330, 400));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(-25, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await w.shot('n-1-a-medias', still: true);
    final half = marker();
    expect(half.left, greaterThan(5));
    expect(half.width, closeTo(home.width, .01));
    for (var i = 0; i < 5; i++) {
      await finger.moveBy(const Offset(24, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await rest();
    expect(title(Section.songs), findsOneWidget);

    expect(marker(), home);

    // Todas, de ida y de vuelta, y en los extremos no pasa nada.
    for (final s in Section.bar.skip(1)) {
      await swipe(-250);
      expect(title(s), findsOneWidget, reason: s.label);
    }
    await swipe(-250);
    expect(title(Section.folders), findsOneWidget);
    for (final s in Section.bar.reversed.skip(1)) {
      await swipe(250);
      expect(title(s), findsOneWidget, reason: s.label);
    }

    // Cada una recuerda por dónde iba, y bajar en una no mueve otra.
    double place() => PrimaryScrollController.of(
      tester.element(find.byType(LibraryPage).first),
    ).offset;
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -300));
    await rest();
    final at = place();
    expect(at, greaterThan(200));
    await swipe(-250);
    expect(title(Section.albums), findsOneWidget);
    expect(place(), 0);
    await swipe(250);
    expect(place(), at);
    // La barra sigue valiendo, también a dos de distancia.
    await tester.tap(find.byIcon(Section.lists.icon).last, warnIfMissed: false);
    // El marcador recorre el camino, aunque la página salte.
    final way = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      way.add(marker().left);
      if (i == 5) await w.shot('n-3-lejos', still: true);
    }
    await rest();
    final end = marker().left;
    expect(way.where((x) => x > 5 && x < end - 5).length, greaterThan(3));
    expect(end, greaterThan(100));
    expect(title(Section.lists), findsOneWidget);
    await w.go(Section.songs);
    await rest();
    expect(place(), at);

    // Buscar tapa las secciones sin perder el sitio.
    await w.tap(find.byTooltip('Buscar'));
    await rest();
    expect(find.byType(TextField), findsOneWidget);
    await tester.binding.handlePopRoute();
    await rest();
    expect(place(), at);

    // Dentro de un álbum no se cambia de sección, y se vuelve al mismo sitio.
    await w.go(Section.albums);
    await rest();
    await tester.tapAt(const Offset(100, 250));
    await rest();
    expect(find.byType(BackButton), findsOneWidget);
    await swipe(-250, y: 500);
    expect(find.byType(BackButton), findsOneWidget);
    await w.shot('n-2-album');
    await tester.binding.handlePopRoute();
    await rest();
    expect(title(Section.albums), findsOneWidget);

    // Sigue el orden elegido, y ocultar la abierta lleva a la primera.
    await Section.keep(w.settings, [
      Section.folders,
      Section.albums,
      Section.songs,
    ]);
    await rest();
    expect(title(Section.albums), findsOneWidget);
    await swipe(250);
    expect(title(Section.folders), findsOneWidget);
    await Section.keep(w.settings, [Section.artists, Section.songs]);
    await rest();
    expect(title(Section.artists), findsOneWidget);
    await swipe(-250);
    expect(title(Section.songs), findsOneWidget);
    await Section.keep(w.settings, Section.bar);
    await rest();
    expect(title(Section.songs), findsOneWidget);

    // Deslizar sobre el mini reproductor no cambia de sección.
    await w.tap(find.byType(TrackRow).at(2));
    await w.until(() => w.player.playing, 'que suene');
    await swipe(-250, y: tester.getCenter(find.byType(MiniPlayer)).dy);
    expect(title(Section.songs), findsOneWidget);

    // De estrecha a ancha y vuelta, en la misma sección.
    await swipe(-250);
    await w.size(1280, 720);
    await rest();
    expect(title(Section.albums), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await w.press(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await rest();
    expect(find.byType(TextField), findsOneWidget);
    await w.size(390, 844);
    await rest();
    await w.go(Section.artists);
    await rest();
    expect(title(Section.artists), findsOneWidget);

    await w.end();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
