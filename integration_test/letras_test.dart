// Letras por palabra, por línea y sin tiempos, en los cuatro reproductores.
// flutter test integration_test/letras_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/lyrics/lrclib.dart';
import 'package:reproductor/lyrics/lyrics_edit_page.dart';
import 'package:reproductor/lyrics/lyrics_view.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/skins/player_skin.dart';

import '../tool/recorrido.dart';

const _byWord = '''
[ti:Prueba]
[00:01.00]
[00:02.00]<00:02.00>Baja <00:02.40>la <00:02.60>luz <00:03.00>del <00:03.30>corredor
[00:05.00]<00:05.00>que <00:05.30>ya <00:05.60>amanece <00:06.40>en <00:06.70>la <00:06.90>cocina
[00:09.00]Una línea bastante más larga que no cabe de una sola vez en la pantalla del móvil
[00:13.00]Café, tostadas y radio
[00:16.00]Abre la ventana
[00:18.00]Suena la calle
[00:20.00]Suena la calle otra vez
''';

const _plain = 'Letra sin tiempos\n\nSe lee entera\ny no se mueve sola';

void main() {
  prepare();

  testWidgets('siguen la canción y dejan saltar', (tester) async {
    // Tres canciones de más de 20 segundos, con letra distinta cada una.
    final folder = await Directory.systemTemp.createTemp('letras');
    final songs =
        Directory(music)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.wav') && f.lengthSync() > 200000)
            .toList()
          ..sort((a, b) => b.lengthSync().compareTo(a.lengthSync()));
    for (final (i, words) in [_byWord, _plain, null].indexed) {
      await songs[i].copy('${folder.path}/$i.wav');
      if (words != null) {
        await File('${folder.path}/$i.lrc').writeAsString(words);
      }
    }

    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(folder.path);
    await w.until(() => w.shows('Canciones'), 'canciones');
    final tracks = {
      for (final r in tester.widgetList<TrackRow>(find.byType(TrackRow)))
        r.track.path.split(RegExp(r'[/\\]')).last: r.track,
    };
    await w.player.play([
      for (final n in ['0.wav', '1.wav', '2.wav']) tracks[n]!,
    ], 0);
    await w.until(() => w.lyrics.lyrics != null, 'la letra');
    await w.player.engine.pause();

    Future<void> rest() async {
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> goTo(int ms) async {
      await w.player.seek(Duration(milliseconds: ms));
      await rest();
    }

    double top(String text) => tester.getTopLeft(find.text(text)).dy;

    await w.tap(find.byType(MiniPlayer));
    await rest();
    expect(find.byType(LyricsView), findsNothing);
    await w.tap(find.byTooltip('Letra'));
    await rest();
    expect(find.byType(LyricsView), findsOneWidget);

    // La línea que toca queda siempre a la misma altura.
    await goTo(13500);
    final height = top('Café, tostadas y radio');
    await goTo(18500);
    expect(top('Suena la calle'), closeTo(height, 12));

    // En los cuatro reproductores y en todos los tamaños.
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
        await rest();
        await goTo(5800);
        await w.shot('l-${s.id}-$name');
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await w.size(390, 844);
    }
    await PlayerSkin.all.first.choose(w.settings);
    await rest();

    // Sonando, avanza sola.
    await goTo(12000);
    await w.player.engine.play();
    await w.until(
      () => w.lyrics.lineAt(w.player.now) == 4,
      'la línea siguiente',
    );
    await rest();
    expect(top('Café, tostadas y radio'), closeTo(height, 12));

    // Tocar una línea salta a ella.
    await w.tapText('Abre la ventana');
    expect(w.player.now.inMilliseconds, inInclusiveRange(15900, 17500));
    await w.player.engine.pause();

    // Mover la letra con el dedo la deja quieta un momento, y luego vuelve.
    await goTo(13500);
    await tester.drag(find.byType(LyricsView), const Offset(0, 160));
    await rest();
    await goTo(16500);
    expect(top('Abre la ventana'), greaterThan(height + 60));
    await tester.pump(const Duration(seconds: 3));
    await rest();
    expect(top('Abre la ventana'), closeTo(height, 12));

    // Por el borde derecho cambia el volumen, sin mover la letra.
    await w.volume.set(.5);
    await tester.dragFrom(const Offset(376, 300), const Offset(0, -100));
    await rest();
    expect(w.volume.level, greaterThan(.7));
    expect(top('Abre la ventana'), closeTo(height, 12));

    // El ajuste de tiempos se nota y se recuerda.
    await w.tap(find.byTooltip('Más opciones').last);
    await w.tapText('Ajustar los tiempos de la letra');
    for (var i = 0; i < 4; i++) {
      await w.tapText('Después');
    }
    await w.shot('l-ajuste');
    expect(w.shows('1,00 s después'), isTrue);
    expect(w.lyrics.lineAt(const Duration(milliseconds: 16500)), 4);
    await tester.binding.handlePopRoute();
    await rest();

    // Sin tiempos se lee entera; sin letra vuelve la carátula y se explica qué hacer.
    await w.player.next();
    await w.until(() => w.shows('Letra sin tiempos'), 'la letra sin tiempos');
    await w.player.engine.pause();
    await w.shot('l-sin-tiempos');
    await w.player.next();
    await w.until(() => w.lyrics.lyrics == null, 'la canción sin letra');
    await rest();
    expect(find.byType(LyricsView), findsNothing);
    await w.tap(find.byTooltip('Letra'));
    await rest();
    expect(w.shows('Esta canción no tiene letra'), isTrue);
    await w.shot('l-sin-letra');

    // Sin conexión lo dice y deja reintentar.
    w.web.fails = 'No hay conexión con LRCLIB';
    await w.tapText('Buscar letra');
    expect(w.shows('No hay conexión con LRCLIB.'), isTrue);
    w.web.fails = null;

    // Si no está la misma, se elige entre las parecidas.
    FoundLyrics one(String title, num seconds, String text) =>
        FoundLyrics.read({
          'trackName': title,
          'artistName': 'Los Faroles',
          'albumName':
              'Un título de álbum que no cabe en una sola línea del todo',
          'duration': seconds,
          'syncedLyrics': text,
          'plainLyrics': 'x',
        })!;
    final seconds = w.player.current!.durationMs / 1000;
    w.web.similar = [
      one('Corredor', seconds, '[00:00.00]Desde Internet'),
      for (var i = 1; i < 9; i++)
        one('Corredor (en directo $i)', seconds + 40 * i, '[00:00.00]Otra $i'),
    ];
    await w.tapText('Buscar letra');
    await rest();
    expect(w.shows('Corredor'), isTrue);
    await w.shot('l-buscar');
    await w.size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await rest();
    await w.shot('l-buscar-estrecho');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await w.size(390, 844);
    await rest();
    await w.tapText('Corredor');
    await w.until(() => w.shows('Desde Internet'), 'la letra de Internet');
    await w.shot('l-internet');

    // Se cambia por otra buscando con otras palabras.
    await w.tap(find.byTooltip('Más opciones').last);
    await w.shot('l-menu');
    await w.tapText('Buscar otra letra');
    await rest();
    await tester.enterText(find.byType(TextField).last, 'otra cosa');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await rest();
    expect(w.web.searched.last, 'otra cosa');
    await w.tapText('Corredor (en directo 1)');
    await w.until(() => w.shows('Otra 1'), 'la otra letra');

    // Y se quita.
    await w.tap(find.byTooltip('Más opciones').last);
    await w.tapText('Quitar la letra de Internet');
    await w.until(() => w.lyrics.lyrics == null, 'que se quite');
    await rest();
    expect(find.byType(LyricsView), findsNothing);
    await w.player.jump(0);
    await w.until(() => w.lyrics.showing, 'que vuelva la letra');
    expect(w.lyrics.delay, const Duration(seconds: 1));

    // Ponerla a mano: escrita, corregida, de un archivo y quitada.
    await w.player.jump(2);
    await w.until(() => w.lyrics.lyrics == null, 'la canción sin letra');
    await w.player.engine.pause();
    await rest();
    await w.tap(find.byTooltip('Letra'));
    await rest();
    await w.tapText('Poner la letra');
    await rest();
    expect(find.byType(LyricsEditPage), findsOneWidget);
    await w.shot('l-poner');
    await w.write(find.byType(TextField), 'Escrita a mano');
    expect(w.shows('Pegar'), isFalse);
    await w.press(LogicalKeyboardKey.escape);
    await rest();
    expect(w.shows('¿Salir sin guardar?'), isTrue);
    await w.tapText('Cancelar');
    await rest();
    await w.tapText('Guardar');
    await w.until(() => w.shows('Escrita a mano'), 'la escrita');
    expect(w.lyrics.lyrics!.own, isTrue);
    expect(w.lyrics.lyrics!.synced, isFalse);
    await rest();
    await w.tap(find.byTooltip('Más opciones').last);
    await w.shot('l-menu-propia');
    await w.tapText('Editar la letra');
    await rest();
    expect(w.shows('Escrita a mano'), isTrue);
    w.songs.words = Uint8List.fromList([0, 1, 2, 0]);
    await w.tapText('Elegir archivo');
    await w.until(() => w.shows('Ese archivo no es una letra'), 'el aviso');
    // En UTF-16, como las guarda el Bloc de notas.
    w.songs.words = Uint8List.fromList([
      0xFF,
      0xFE,
      for (final c in '[00:00.00]De un archivo\n[00:09.00]Ñandú'.codeUnits) ...[
        c & 0xFF,
        c >> 8,
      ],
    ]);
    await w.tapText('Elegir archivo');
    await rest();
    await w.shot('l-editar');
    await w.size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await rest();
    await w.shot('l-editar-estrecho');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await w.size(390, 844);
    await rest();
    await w.tapText('Guardar');
    await w.until(() => w.shows('De un archivo'), 'la del archivo');
    expect(w.lyrics.lyrics!.synced, isTrue);
    await rest();
    await w.tap(find.byTooltip('Más opciones').last);
    await w.tapText('Quitar la letra que pusiste');
    await w.until(() => w.lyrics.lyrics == null, 'que se quite');

    await w.press(LogicalKeyboardKey.escape);
    await rest();
    expect(find.byType(LyricsView), findsNothing);
    await w.end();
    await folder.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
