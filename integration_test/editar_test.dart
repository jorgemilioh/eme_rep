// Editar los datos a mano, también con la canción sonando, y elegir qué buscar.
// flutter test integration_test/editar_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/data/choose_page.dart';
import 'package:reproductor/data/edit_page.dart';
import 'package:reproductor/data/song_data.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/library/sections.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('los datos se editan a mano', (tester) async {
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

    Future<Track> now(int id) async => (await w.library.tracks(
      filter: allTracks,
      sort: Sort.album,
      offset: 0,
      limit: 1000,
    )).firstWhere((t) => t.id == id);
    Finder field(Field f) => find.descendant(
      of: find.bySemanticsLabel(f.label),
      matching: find.byType(TextField),
    );
    final covers = Directory(w.model.coversDir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('_l.jpg'));

    // La que está sonando.
    await w.go(Section.songs);
    await rest();
    await w.tap(find.byType(TrackRow).first);
    await w.until(() => w.player.playing, 'el sonido');
    final song = w.player.current!;
    final bytes = await File(song.path).readAsBytes();
    await w.tap(find.byTooltip('Más opciones').first);
    await w.shot('e-1-menu');
    await w.tapText('Editar datos');
    await rest();
    expect(find.byType(EditPage), findsOneWidget);
    await w.shot('e-2-editar');

    FilledButton save() => tester.widget(
      find.ancestor(
        of: find.text('Guardar'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(save().onPressed, isNull);
    await w.write(field(Field.title), '  ');
    await rest();
    expect(w.shows('El título no puede quedar vacío'), isTrue);
    expect(save().onPressed, isNull);

    // Un Escape de más no pierde lo escrito.
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    expect(w.shows('¿Salir sin guardar?'), isTrue);
    await w.tapText('Cancelar');
    await rest();
    expect(find.byType(EditPage), findsOneWidget);

    await w.write(field(Field.title), 'Título a mano');
    await w.write(field(Field.artist), 'Otra voz');
    w.songs.image = await covers.last.readAsBytes();
    await w.tapText('Cambiar carátula');
    await rest();
    await w.shot('e-3-escrito');
    await w.tapText('Guardar');
    await w.until(() => w.shows('Datos guardados'), 'el aviso');
    expect(find.byType(EditPage), findsNothing);
    expect((await now(song.id)).title, 'Título a mano');
    expect(w.player.current!.title, 'Título a mano');
    expect(w.data.saved, {song.id});
    expect((await File(song.path).readAsBytes()).length, isNot(bytes.length));
    // Sigue sonando como si nada.
    expect(w.player.playing, isTrue);
    final at = w.player.position.value;
    await w.until(() => w.player.position.value > at, 'que avance');
    expect(w.player.current!.id, song.id);
    await w.shot('e-4-guardado');

    // Un archivo protegido: queda en la app, y se puede guardar después.
    await w.player.toggle();
    final other = (await w.library.tracks(
      filter: allTracks,
      sort: Sort.album,
      offset: 0,
      limit: 50,
    )).firstWhere((t) => t.id != song.id && t.path.endsWith('.wav'));
    Process.runSync('attrib', ['+R', other.path]);
    String? said;
    await tester.runAsync(
      () async => said = await w.data.edit([other], {Field.genre: 'Blues'}),
    );
    expect(said, contains('queda solo en la app'));
    expect(w.data.unsaved, {other.id});
    Process.runSync('attrib', ['-R', other.path]);
    await w.tap(find.byTooltip('Ajustes'));
    await rest();
    await w.tapText('Datos de la música');
    await rest();
    await tester.scrollUntilVisible(
      find.text('Guardar en los archivos'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await rest();
    await w.shot('e-5-solo-en-la-app');
    await w.tapText('Guardar en los archivos');
    await w.until(() => w.data.unsaved.isEmpty, 'guardarla');
    expect(w.data.saved, {song.id, other.id});

    // Elegir: por carpetas, artistas, álbumes o canciones.
    await tester.scrollUntilVisible(
      find.text('Elegir qué buscar'),
      -200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await w.tapText('Elegir qué buscar');
    await rest();
    expect(find.byType(ChoosePage), findsOneWidget);
    for (final name in ['Canciones', 'Artistas', 'Carpetas']) {
      await w.tap(find.widgetWithText(ChoiceChip, name));
      await rest();
      expect(find.byType(Checkbox), findsWidgets, reason: name);
      await w.shot('e-6-$name');
    }
    await w.tap(find.widgetWithText(ChoiceChip, 'Artistas'));
    await rest();
    await w.write(find.byType(TextField), 'duo');
    await rest();
    expect(find.byType(Checkbox), findsOneWidget);
    await w.tap(find.byType(Checkbox));
    await rest();
    expect(w.shows('Buscar datos de 2 canciones'), isTrue);
    await w.write(find.byType(TextField), 'nada así');
    await rest();
    expect(w.shows('Nada con «nada así».'), isTrue);
    await w.write(find.byType(TextField), '');
    // La elección se conserva, y los álbumes de ese artista salen marcados.
    await w.tap(find.widgetWithText(ChoiceChip, 'Álbumes'));
    await rest();
    final on = tester
        .widgetList<Checkbox>(find.byType(Checkbox))
        .where((c) => c.value ?? false);
    expect(on, hasLength(1));
    await w.shot('e-7-elegido');
    await w.size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await rest();
    await w.shot('e-7-estrecho');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await w.size(1280, 720);
    await rest();
    await w.shot('e-7-ventana');
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    expect(find.byType(ChoosePage), findsNothing);
    await w.size(390, 844);

    // Todas las de un artista.
    await tester.binding.handlePopRoute();
    await rest();
    await tester.binding.handlePopRoute();
    await rest();
    await w.go(Section.artists);
    await rest();
    await w.tap(find.byType(GroupRow).first);
    await rest();
    await w.tap(find.byTooltip('Más opciones').first);
    await w.shot('e-8-menu-artista');
    await w.tapText('Editar datos de todas');
    await rest();
    expect(field(Field.title), findsNothing);
    await tester.scrollUntilVisible(
      field(Field.genre),
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await w.write(field(Field.genre), 'Folk');
    await rest();
    await w.shot('e-9-varias');
    await w.tapText('Guardar');
    await w.until(() => w.shows('Datos guardados'), 'el aviso');
    expect(w.data.saved.length, greaterThan(2));
    expect(w.data.unsaved, isEmpty);
    final folk = await w.library.tracksById(
      ids: Int64List.fromList([...w.data.saved]),
    );
    expect(folk.where((t) => t.genre == 'Folk').length, greaterThan(1));

    // Y todo vuelve a ser idéntico al principio.
    await tester.runAsync(() => w.data.undo(w.data.fixed));
    expect(w.data.fixed, isEmpty);
    expect((await now(song.id)).title, song.title);
    expect(await sameMusic(own), isTrue);
    await w.end();
    await own.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 200)));
}
