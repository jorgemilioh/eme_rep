// Cola, listas, favoritas y sesión, con la app entera y sonido de verdad.
// flutter test integration_test/reproduccion_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/play_queue.dart';
import 'package:reproductor/player/queue_list.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('cola, listas y sesión', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');

    List<String> rows() => [
      for (final r in tester.widgetList<TrackRow>(find.byType(TrackRow)))
        r.track.title,
    ];
    List<String> queue() => [
      for (final e in w.player.queue.entries) e.track.title,
    ];
    final titles = rows();

    // Una canción a una lista nueva, y otra a la misma.
    await tester.longPress(find.text(titles[2]));
    await tester.pump(const Duration(milliseconds: 600));
    await w.shot('a-menu');
    await w.tapText('Añadir a una lista');
    await w.tapText('Lista nueva');
    await tester.enterText(find.byType(TextField), 'Viaje');
    await w.shot('b-nombre');
    await w.tapText('Crear');
    await w.until(() => w.shows('1 canción en «Viaje»'), 'el aviso');
    for (final (i, says) in [
      (1, '1 canción en «Viaje»'),
      (1, 'Ya estaba en «Viaje»'),
      (0, '1 canción en «Viaje»'),
    ]) {
      await w.tap(find.byTooltip('Más opciones').at(i));
      await w.tapText('Añadir a una lista');
      await w.tapText('Viaje');
      await w.until(() => w.shows(says), says);
    }
    await w.tap(find.byTooltip('Más opciones').at(3));
    await w.tapText('Añadir a favoritas');

    await w.go(Section.lists);
    await w.until(() => w.shows('Viaje'), 'la lista');
    expect(w.shows('3 canciones'), isTrue);
    await w.shot('c-listas');
    await w.tapText('Favoritas');
    expect(rows(), [titles[3]]);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 600));

    await w.tapText('Viaje');
    expect(rows(), [titles[2], titles[1], titles[0]]);
    await w.shot('d-lista');
    // Se arrastra la primera hasta el final.
    Finder inQueue(Finder f) =>
        find.descendant(of: find.byType(QueueList), matching: f);
    Future<void> drag(Finder handle, double rows) async {
      final g = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(0, TrackSliver.rowHeight * rows / 10));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await g.up();
      await tester.pump(const Duration(milliseconds: 600));
    }

    final handles = find.byIcon(Icons.drag_handle_rounded);
    await drag(handles.first, 2.2);
    await w.until(() => rows().last == titles[2], 'la lista ordenada');
    expect(rows(), [titles[1], titles[0], titles[2]]);

    // La lista suena en su orden y la cola se puede cambiar.
    await w.tapText('Reproducir');
    await w.until(() => w.player.playing, 'que suene');
    expect(queue(), rows());
    await w.tap(find.byType(MiniPlayer));
    await tester.pump(const Duration(milliseconds: 600));
    await w.tap(find.byTooltip('Cola'));
    expect(find.byType(QueueList), findsOneWidget);
    await w.shot('e-cola');
    await drag(inQueue(handles).at(2), -1.2);
    expect(queue(), [titles[1], titles[2], titles[0]]);
    await w.tap(find.byTooltip('Quitar').at(1));
    expect(queue(), [titles[1], titles[0]]);
    await w.tap(find.byTooltip('Repetir la cola').last);
    expect(w.player.queue.repeat, Repeat.all);
    await w.tap(find.byTooltip('Aleatorio').last);
    expect(w.player.queue.shuffled, isTrue);
    // Los botones de la cola enseñan cómo están.
    expect(find.byTooltip('Quitar aleatorio'), findsNWidgets(2));
    expect(find.byTooltip('Repetir esta canción'), findsNWidgets(2));

    // Adelantar casi hasta el final pasa sola a la siguiente, y la cola da la vuelta.
    final sounding = w.player.current!;
    await w.player.seek(Duration(milliseconds: sounding.durationMs - 1500));
    await w.until(() => w.player.current!.id != sounding.id, 'el cambio solo');
    expect(w.player.playing, isTrue);
    await w.shot('f-cola-aleatoria');
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 600));
    final bar = tester.getRect(find.byType(Slider));
    await tester.tapAt(Offset(bar.center.dx, bar.center.dy));
    await tester.pump(const Duration(milliseconds: 600));
    final half = w.player.current!.durationMs / 2;
    expect(
      w.player.position.value.inMilliseconds,
      closeTo(half, half * .25 + 1000),
    );
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));

    // Al cerrar y abrir sigue igual, en pausa y por el mismo sitio.
    await w.player.engine.pause();
    await tester.pump(const Duration(milliseconds: 300));
    final (before, at, track) = (
      queue(),
      w.player.position.value,
      w.player.current!.id,
    );
    await w.close();
    await w.open();
    await w.show();
    await w.until(() => find.byType(MiniPlayer).evaluate().isNotEmpty, 'mini');
    expect(queue(), before);
    expect(w.player.current!.id, track);
    expect(w.player.playing, isFalse);
    expect(w.player.queue.shuffled, isTrue);
    await w.press(LogicalKeyboardKey.space);
    await w.until(() => w.player.playing, 'la barra espaciadora');
    await tester.pump(const Duration(seconds: 1));
    expect(
      (w.player.position.value - at).inMilliseconds,
      inInclusiveRange(0, 4000),
    );

    // Borrar la lista pide confirmación.
    await w.size(1280, 720);
    await w.tap(find.text('Listas').first);
    await w.shot('g-ancha-listas');
    await w.tapText('Viaje');
    await w.tap(find.byTooltip('Más opciones').first);
    await w.tapText('Borrar lista');
    await w.shot('h-borrar');
    expect((await w.library.playlists()).length, 1);
    await w.tapText('Borrar');
    await w.until(() => !w.shows('Viaje'), 'que se borre');
    expect(await w.library.playlists(), isEmpty);
    expect(await w.library.count(filter: _all), w.model.count);
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 100)));
}

const _all = Filter(kind: FilterKind.all, value: '');
