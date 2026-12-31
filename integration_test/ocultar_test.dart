// Ocultar carpetas, también mientras suena algo de ellas, y volver a verlas.
// flutter test integration_test/ocultar_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/settings_page.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/library/sections.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('una carpeta oculta ni se ve ni suena', (tester) async {
    final own = await copyMusic();
    // Una carpeta con canciones sueltas y otra dentro, como la de WhatsApp.
    final voice = Directory('${own.path}/Audios');
    await Directory('${voice.path}/Enviados').create(recursive: true);
    final some = await File('${own.path}/Ana Lago/Rosa náutica/01.wav')
        .readAsBytes();
    await File('${voice.path}/a.wav').writeAsBytes([...some, 0, 0]);
    await File('${voice.path}/Enviados/b.wav')
        .writeAsBytes([...some, 0, 0, 0, 0]);

    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(own.path);
    await w.until(() => w.model.progress.value == null, 'el escaneo');
    Future<List<Track>> all() => w.library.tracks(
      filter: allTracks,
      sort: Sort.title,
      offset: 0,
      limit: 1000,
    );
    bool voiced(Track t) => t.path.contains('Audios');
    final tracks = await all();
    final (ours, rest) = (
      tracks.where(voiced).toList(),
      tracks.where((t) => !voiced(t)).toList(),
    );
    expect(ours, hasLength(2));
    final list = await w.library.createPlaylist(name: 'Mía');
    await w.library.addToPlaylist(
      id: list,
      tracks: Int64List.fromList([ours.first.id, rest.first.id]),
    );
    Future<int> inList() => w.library.count(
      filter: Filter(kind: FilterKind.playlist, value: '$list'),
    );

    // Suena una de las que se van a ocultar.
    await w.player.play([ours.first, rest.first, ours.last, rest[1]], 0);
    await w.until(
      () => w.player.position.value.inMilliseconds > 0,
      'el sonido',
    );
    await w.go(Section.folders);
    Finder menuOf(String name) => find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(GroupRow)),
      matching: find.byTooltip('Más opciones'),
    );
    await tester.scrollUntilVisible(
      find.text('Audios'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await w.shot('o-1-carpetas');
    await w.tap(menuOf('Audios'));
    await w.shot('o-2-menu');
    await w.tapText('Ocultar carpeta');
    await w.shot('o-3-pregunta');
    await w.tapText('Cancelar');
    expect(w.model.count, tracks.length);

    await w.tap(menuOf('Audios'));
    await w.tapText('Ocultar carpeta');
    await w.tapText('Ocultar');
    await w.until(() => w.player.current?.id == rest.first.id, 'la siguiente');
    await w.shot('o-4-oculta');
    expect(w.player.playing, isTrue);
    expect(
      [for (final e in w.player.queue.entries) e.track.id],
      [rest.first.id, rest[1].id],
    );
    expect(w.model.count, rest.length);
    expect(await inList(), 1);
    expect(find.text('Audios'), findsNothing);
    expect(await w.library.search(text: ours.first.title, limit: 50), [
      for (final t in await w.library.search(text: ours.first.title, limit: 50))
        if (!voiced(t)) t,
    ]);
    expect(await File(ours.first.path).exists(), isTrue);
    await w.model.rescan();
    expect(w.model.count, rest.length);

    // Se vuelve a ver desde su página, sin que haya cambiado nada más.
    await w.tap(find.byTooltip('Carpetas ocultas'));
    await w.shot('o-5-ocultas');
    await w.tapText('Mostrar');
    await w.until(() => w.model.count == tracks.length, 'que vuelvan');
    expect(find.textContaining('No hay ninguna'), findsOneWidget);
    expect(await inList(), 2);
    await w.tap(find.byTooltip('Volver').last);

    // Desde dentro de la carpeta, y con «Deshacer».
    await w.until(() => w.shows('Enviados'), 'las carpetas');
    await tester.ensureVisible(find.text('Enviados'));
    await w.tapText('Enviados');
    await w.tap(find.byTooltip('Más opciones').first);
    await w.tapText('Ocultar carpeta');
    await w.until(() => w.model.count == tracks.length - 1, 'que se vaya');
    await w.shot('o-6-desde-dentro');
    expect(find.text('Enviados'), findsNothing);
    await w.tapText('Deshacer');
    await w.until(() => w.model.count == tracks.length, 'que vuelva');

    // Con todo oculto queda cómo volver.
    for (final f in await w.library.folders()) {
      await w.model.hideFolder(f.path);
    }
    await w.until(() => w.shows('Ver carpetas ocultas'), 'la pantalla vacía');
    await w.shot('o-7-todo-oculto');
    await w.tapText('Ver carpetas ocultas');
    expect(find.byType(QuietButton), findsWidgets);
    await w.tap(find.text('Mostrar').first);
    await w.until(() => w.model.count > 0, 'que vuelva algo');
    await w.end();
    await own.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
