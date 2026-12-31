import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/song_names.dart';

import 'data_test.dart' show song;

void main() {
  test('quita lo que le sobra al título, y solo eso', () {
    for (final (from, to) in [
      ('Corredor (Official Video)', 'Corredor'),
      ('Corredor [HD] (Letra)', 'Corredor'),
      ('Corredor - Remastered 2011', 'Corredor'),
      ('Corredor - 2011 Remaster', 'Corredor'),
      ('Corredor | Video Oficial', 'Corredor'),
      ('Corredor feat. Ana', 'Corredor'),
      ('Corredor (ft. Ana)', 'Corredor'),
      ('03 - Corredor', 'Corredor'),
      ('01. Corredor', 'Corredor'),
      ('Corredor_de_fondo', 'Corredor de fondo'),
      ('Corredor (en directo)', 'Corredor (en directo)'),
      ('Los Faros - Video a medias', 'Los Faros - Video a medias'),
      ('99 Globos', '99 Globos'),
      ('Audio', 'Audio'),
      ('(Letra)', '(Letra)'),
    ]) {
      expect(cleaned(from), to, reason: from);
    }
  });

  test('se queda con el primer artista', () {
    for (final (from, to) in [
      ('Los Faros', 'Los Faros'),
      ('Los Faros, Ana Lago', 'Los Faros'),
      ('Los Faros feat. Ana', 'Los Faros'),
      ('Los Faros & Ana', 'Los Faros'),
      ('AC/DC', 'AC/DC'),
      ('Los Faros;Ana', 'Los Faros'),
      ('LosFarosVEVO', 'LosFaros'),
      ('Los Faros - Topic', 'Los Faros'),
      ('', ''),
    ]) {
      expect(mainArtist(from), to, reason: from);
    }
  });

  test('prueba del nombre que tiene a otros más sencillos', () {
    List<(String, String)> names(String title, String artist) => [
      for (final n in namesOf(song(1, title, artist: artist)))
        (n.title, n.artist),
    ];
    // Si no sobra nada, no se pregunta dos veces lo mismo.
    expect(names('Corredor', 'Los Faros'), [('Corredor', 'Los Faros')]);
    expect(names('Los Faros - Corredor (Official Video)', 'Canal de Ana'), [
      ('Los Faros - Corredor (Official Video)', 'Canal de Ana'),
      ('Los Faros - Corredor', 'Canal de Ana'),
      ('Corredor', 'Los Faros'),
    ]);
  });
}
