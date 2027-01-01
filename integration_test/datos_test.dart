// Completar datos: de un álbum, de una canción y de toda la biblioteca.
// flutter test integration_test/datos_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/data/choose_page.dart';
import 'package:reproductor/data/library_data_page.dart';
import 'package:reproductor/data/edition.dart';
import 'package:reproductor/data/review_page.dart';
import 'package:reproductor/data/sound_page.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('se completan en los archivos, y se puede volver atrás', (
    tester,
  ) async {
    final own = await copyMusic();
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(own.path);
    await w.until(() => w.model.progress.value == null, 'el escaneo');

    Future<void> rest() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<List<Track>> all() => w.library.tracks(
      filter: allTracks,
      sort: Sort.album,
      offset: 0,
      limit: 1000,
    );
    Future<Track> now(int id) async =>
        (await all()).firstWhere((t) => t.id == id);

    // El mismo disco, con el año y el género que faltan y otro nombre de artista.
    var by = '';
    Edition edition(List<Track> tracks) => Edition(
      id: 'e',
      group: 'g',
      title: tracks.first.album.isEmpty ? 'Suelto' : tracks.first.album,
      artist: by.isEmpty ? tracks.first.artist : by,
      date: '1987-02-01',
      kind: EditionKind.album,
      official: true,
      count: tracks.length,
      genre: 'Dream pop',
      songs: [
        for (final (i, t) in tracks.indexed)
          (
            title: t.title,
            artist: t.artist,
            ms: t.durationMs,
            disc: 1,
            no: i + 1,
          ),
      ],
    );
    w.music.finds = (tracks) => [
      if (tracks.first.album != 'Ceniza') edition(tracks),
      for (var i = 1; i < 6 && tracks.first.album != 'Ceniza'; i++)
        Edition(
          id: 'e$i',
          group: 'g$i',
          title: '${tracks.first.album} (edición especial $i)',
          artist: 'Varios',
          date: '',
          kind: EditionKind.compilation,
          official: true,
          count: 20 + i,
          songs: edition(tracks).songs,
        ),
    ];
    final covers = Directory(w.model.coversDir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('_l.jpg'));
    w.music.art = await covers.first.readAsBytes();

    // Un álbum entero.
    final album = (await w.library.albums()).firstWhere((a) => a.tracks > 4);
    final before = await w.library.tracks(
      filter: Filter(kind: FilterKind.album, value: album.key),
      sort: Sort.album,
      offset: 0,
      limit: 100,
    );
    final bytes = await File(before.first.path).readAsBytes();
    await w.go(Section.albums);
    await rest();
    await tester.scrollUntilVisible(
      find.text(album.title),
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await rest();
    await w.tapText(album.title);
    await rest();
    await w.tap(find.byTooltip('Más opciones').first);
    by = 'Otro nombre';
    await w.tapText('Completar datos del álbum');
    await rest();
    expect(find.byType(ReviewPage), findsOneWidget);
    expect(w.shows('Rellenar'), isTrue);
    expect(w.shows('1987'), isTrue);
    await w.shot('d-1-album');
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await w.shot('d-1-album-abajo');

    // Se puede elegir otra edición.
    await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
    await rest();
    await w.tapText('Elegir otro');
    await rest();
    await w.shot('d-2-elegir');
    await w.tapText('${album.title} (edición especial 2)');
    await rest();
    expect(find.textContaining('edición especial 2'), findsWidgets);
    await w.tapText('Elegir otro');
    await rest();
    await w.tapText(album.title);
    await rest();

    await tester.scrollUntilVisible(
      find.text('Aplicar'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ReviewPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await w.tapText('Aplicar');
    await w.until(() => w.shows('Datos completados'), 'el aviso');
    await w.shot('d-3-aplicado');
    final first = await now(before.first.id);
    expect(first.genre, 'Dream pop');
    // Lo que ya tenía no se cambia sin pedirlo.
    expect(before.first.year, isNotNull);
    expect(first.year, before.first.year);
    expect(first.artist, before.first.artist);
    if (before.first.albumArtist.isNotEmpty) {
      expect(first.albumArtist, before.first.albumArtist);
    }
    // También en sus archivos, sin dejar nada al lado.
    expect(w.data.saved, {for (final t in before) t.id});
    expect(w.data.unsaved, isEmpty);
    final changed = await File(before.first.path).readAsBytes();
    expect(changed.length, greaterThan(bytes.length));
    expect(
      File(before.first.path).parent.listSync().map((f) => f.path).toSet(),
      hasLength(before.length),
    );
    await w.tapText('Deshacer');
    await w.until(() => w.data.fixed.isEmpty, 'volver atrás');
    expect(await sameMusic(own), isTrue);
    expect((await now(before.first.id)).genre, before.first.genre);
    expect(w.data.fixed, isEmpty);
    by = '';

    // Lo que se elija.
    await w.tap(find.byTooltip('Ajustes'));
    await rest();
    await w.shot('d-4-ajustes');
    await w.tapText('Datos de la música');
    await rest();
    expect(find.byType(LibraryDataPage), findsOneWidget);
    await w.shot('d-5-inicio');
    await w.tapText('Elegir qué buscar');
    await w.until(
      () => find.byType(Checkbox).evaluate().isNotEmpty,
      'la lista',
    );
    await w.shot('d-5-elegir');
    await w.tapText('Marcar todo');
    await rest();
    w.music.slow = const Duration(milliseconds: 400);
    await w.tap(find.textContaining('Buscar datos de'));
    await w.until(() => w.data.pending.length > 2, 'los primeros');
    expect(w.data.searching, isTrue);
    await w.shot('d-6-buscando');
    // Se pueden usar mientras se buscan los demás.
    final early = w.data.sure.first;
    await tester.runAsync(() => w.data.apply(early.proposal, early.fills));
    expect(w.data.saved, isNotEmpty);
    await w.until(() => !w.data.searching, 'la búsqueda');
    w.music.slow = Duration.zero;
    expect(w.data.pending, isNotEmpty);
    expect(w.data.missing.map((m) => m.first.album), contains('Ceniza'));
    await rest();
    await w.shot('d-6-encontrado');
    await w.size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await rest();
    await w.shot('d-6-estrecho');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await w.size(1280, 720);
    await rest();
    await w.shot('d-6-ventana');
    await w.size(390, 844);
    await rest();
    await w.tap(find.textContaining('Aplicar los'));
    await w.until(() => w.data.working == null, 'aplicar todo');
    await rest();
    expect(w.data.pending.where((p) => p.proposal.sure), isEmpty);
    expect(w.data.fixed, isNotEmpty);
    await w.shot('d-7-aplicado');

    // Lo completado sigue tras volver a escanear.
    final done = w.data.fixed.last;
    await w.model.rescan();
    expect((await now(done)).genre, 'Dream pop');

    // Volver a los datos de antes solo en las que se elijan.
    final sheet = find
        .descendant(
          of: find.byType(LibraryDataPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Ver canciones'),
      300,
      scrollable: sheet,
    );
    final fixed = {...w.data.fixed};
    await w.tapText('Ver canciones');
    await w.until(
      () => find.byType(PickRow).evaluate().isNotEmpty,
      'las corregidas',
    );
    await rest();
    await w.shot('d-13-corregidas');
    final back = tester.widget<PickRow>(find.byType(PickRow).at(1)).title;
    await w.tap(find.byType(PickRow).at(1));
    await w.write(find.byType(TextField).hitTestable(), 'zzz');
    await rest();
    expect(find.byType(PickRow), findsNothing);
    await w.write(find.byType(TextField).hitTestable(), '');
    await rest();
    await w.shot('d-13-una');
    await w.tapText('Datos de antes en 1 canción');
    await rest();
    await w.shot('d-13-confirmar');
    await w.tapText('Volver');
    await w.until(
      () => w.data.working == null && w.data.fixed.length < fixed.length,
      'volver atrás en una',
    );
    final gone = fixed.difference(w.data.fixed);
    expect(gone, hasLength(1));
    expect((await now(gone.single)).title, back);
    expect((await now(gone.single)).genre, isEmpty);
    expect((await now(w.data.fixed.first)).genre, 'Dream pop');
    await rest();

    // Con la clave puesta, una canción se reconoce por cómo suena.
    await tester.scrollUntilVisible(
      find.text('Poner la clave'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(LibraryDataPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await w.shot('d-10-sonido');
    await w.tapText('Poner la clave');
    await rest();
    expect(find.byType(SoundPage), findsOneWidget);
    await w.shot('d-10-claves');
    // Sin escribir nada no hay qué guardar.
    await w.tapText('Guardar');
    expect(find.byType(SoundPage), findsOneWidget);
    await w.write(find.byType(TextField).hitTestable(), ' mia/ ');
    await w.shot('d-10-claves-puestas');
    await w.tapText('Guardar');
    await rest();
    expect(find.byType(SoundPage), findsNothing);
    expect(w.sound.user, 'mia');
    expect(w.shows('Cambiar la clave'), isTrue);
    await tester.binding.handlePopRoute();
    await rest();
    await tester.binding.handlePopRoute();
    await rest();

    // Las de prueba duran demasiado poco para reconocerlas.
    final apart = await Directory.systemTemp.createTemp('melodia');
    await File('${apart.path}/pista 1.wav').writeAsBytes(melody(20));
    await w.model.addFolder(apart.path);
    await w.until(() => w.model.progress.value == null, 'el escaneo');
    final long = (await all()).firstWhere((t) => t.title == 'pista 1');
    w.music.finds = (_) => const [];
    w.sound.ids = const ['una'];
    w.music.heard = Edition(
      id: 'oida',
      group: 'oida',
      title: 'El disco de verdad',
      artist: 'Quien canta',
      date: '1999',
      kind: EditionKind.album,
      official: true,
      count: 9,
      heard: true,
      songs: const [
        (title: 'Su nombre', artist: 'Quien canta', ms: null, disc: 1, no: 3),
      ],
    );
    final others = (await all()).where((t) => t.id != long.id);
    await tester.runAsync(() => w.data.searchIn([others.first.id, long.id]));
    await w.until(() => !w.data.searching, 'la búsqueda');
    expect(w.sound.prints.single, startsWith('AQ'));
    expect(w.data.pending.last.tracks.single.id, long.id);
    expect(w.data.pending.last.proposal.heard, isTrue);
    expect(w.data.pending.last.proposal.sure, isFalse);

    // Sin conexión, se dice.
    w.music.fails = 'No hay conexión con MusicBrainz';
    await w.go(Section.songs);
    await rest();
    await w.shot('d-8-canciones');
    await w.tap(find.byTooltip('Más opciones').first);
    await w.shot('d-8-menu');
    await w.tapText('Completar datos');
    await rest();
    expect(w.shows('No hay conexión con MusicBrainz.'), isTrue);
    w.music.slowArt = const Duration(seconds: 8);
    await w.shot('d-9-sin-conexion');
    w.music.fails = null;
    w.music.slowHas = const Duration(seconds: 3);
    await w.tapText('Reconocer por el sonido');
    await rest();
    expect(w.shows('Buscando su carátula…'), isTrue);
    await w.shot('d-11-buscando-caratula');
    await w.until(() => !w.shows('Buscando su carátula…'), 'si tiene carátula');
    w.music.slowHas = Duration.zero;
    await w.shot('d-11-reconocida');
    // La carátula tarda, pero no hay que esperarla.
    final here = find
        .descendant(
          of: find.byType(ReviewPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Aplicar'),
      200,
      scrollable: here,
    );
    await rest();
    expect(find.textContaining('Puedes aplicar ya'), findsOneWidget);
    await w.tapText('Carátula');
    await w.shot('d-11-caratula');
    final one = (await w.library.tracks(
      filter: allTracks,
      sort: Sort.title,
      offset: 0,
      limit: 1,
    )).single;
    await w.tapText('Aplicar');
    await w.until(
      () => find.textContaining('en cuanto llegue').evaluate().isNotEmpty,
      'el aviso',
    );
    expect((await now(one.id)).cover, one.cover);
    for (var i = 0; i < 15; i++) {
      if ((await now(one.id)).cover != one.cover) break;
      await rest();
    }
    expect((await now(one.id)).cover, isNot(one.cover));
    await tester.binding.handlePopRoute();
    await rest();

    // Aplicar antes de saber si tiene carátula: se pone sola.
    final plain = (await w.library.tracks(
      filter: allTracks,
      sort: Sort.title,
      offset: 0,
      limit: 200,
    )).firstWhere((t) => t.cover == null && t.durationMs > 0);
    w.music.finds = (tracks) => [edition(tracks)];
    w.music.slowArt = Duration.zero;
    w.music.slowHas = const Duration(seconds: 6);
    final page = tester.element(find.byType(Scrollable).first);
    unawaited(showReview(page, [plain]));
    await rest();
    await w.shot('d-12-abierta');
    await tester.scrollUntilVisible(
      find.text('Aplicar'),
      200,
      scrollable: here,
    );
    expect(find.textContaining('Puedes aplicar ya'), findsOneWidget);
    await w.shot('d-12-aplicar-ya');
    await w.tapText('Aplicar');
    await w.until(() => find.byType(ReviewPage).evaluate().isEmpty, 'cerrar');
    for (var i = 0; i < 15 && (await now(plain.id)).cover == null; i++) {
      await rest();
    }
    expect((await now(plain.id)).cover, isNotNull);

    await w.data.undo(w.data.fixed);
    expect((await now(done)).genre, isEmpty);
    expect(await sameMusic(own), isTrue);
    await w.end();
    await own.delete(recursive: true);
    await apart.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 200)));
}
