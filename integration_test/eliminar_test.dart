// Eliminar una canción desde el reproductor, también mientras suena.
// flutter test integration_test/eliminar_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
//   [--dart-define=PAPELERA=true]  usa la papelera de verdad
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('se elimina aunque esté sonando, y vuelve si se recupera', (
    tester,
  ) async {
    final own = await copyMusic();
    final bin = await Directory.systemTemp.createTemp('papelera');
    final w = await Walk.start(tester);
    w.songs.bin = bin;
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
    final tracks = await all();
    final first = tracks.first;
    final list = await w.library.createPlaylist(name: 'Mía');
    await w.library.addToPlaylist(
      id: list,
      tracks: Int64List.fromList([first.id, tracks[1].id]),
    );
    await w.library.setLiked(id: first.id, liked: true);
    Future<int> inList() => w.library.count(
      filter: Filter(kind: FilterKind.playlist, value: '$list'),
    );

    await w.player.play(tracks, 0);
    await w.until(
      () => w.player.position.value.inMilliseconds > 0,
      'el sonido',
    );
    await w.go(Section.songs);
    await w.tap(find.byTooltip('Más opciones').first);
    await w.shot('x-1-menu');
    await tester.scrollUntilVisible(
      find.text('Eliminar del dispositivo'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await w.tapText('Eliminar del dispositivo');
    await w.shot('x-2-pregunta');
    await w.tapText('Cancelar');
    expect(await File(first.path).exists(), isTrue);

    await w.tap(find.byTooltip('Más opciones').first);
    await w.tapText('Eliminar del dispositivo');
    await w.tapText('Eliminar');
    await w.until(() => w.player.current?.id == tracks[1].id, 'la siguiente');
    await w.shot('x-3-eliminada');
    expect(find.textContaining('papelera'), findsOneWidget);
    expect(await File(first.path).exists(), isFalse);
    expect(w.player.playing, isTrue);
    expect(w.model.count, tracks.length - 1);
    expect(w.shows(first.title), isFalse);
    expect(await inList(), 1);
    await w.model.rescan();
    expect(w.model.count, tracks.length - 1);

    // Como en Android: para siempre, sin papelera.
    if (!const bool.fromEnvironment('PAPELERA')) {
      w.songs.erases = true;
      final next = (await all()).first;
      await w.tap(find.byTooltip('Más opciones').first);
      await w.tapText('Eliminar del dispositivo');
      await w.shot('x-4-como');
      await w.tapText('Cancelar');
      expect(await File(next.path).exists(), isTrue);
      await w.tap(find.byTooltip('Más opciones').first);
      await w.tapText('Eliminar del dispositivo');
      await w.tapText('Eliminar para siempre');
      await w.until(() => w.model.count == tracks.length - 2, 'el borrado');
      await w.shot('x-5-para-siempre');
      expect(find.text('Eliminada para siempre'), findsOneWidget);
      expect(await File(next.path).exists(), isFalse);
      expect(await bin.list().length, 1);
    }

    // Recuperada de la papelera, y de paso en otra carpeta.
    if (!const bool.fromEnvironment('PAPELERA')) {
      final other = await Directory('${own.path}/otra').create();
      final name = first.path.split(RegExp(r'[\\/]')).last;
      await File('${bin.path}/$name').rename('${other.path}/$name');
      await w.model.rescan();
      final back = (await all()).firstWhere((t) => t.id == first.id);
      expect(back.liked, isTrue);
      expect(back.path, contains('otra'));
      expect(await inList(), 1);
    }
    await w.end();
    await own.delete(recursive: true);
    await bin.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
