// Prueba con los servicios de verdad: cuánto tardan y qué encuentran.
// flutter test tool/fuentes.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/data/edition.dart';
import 'package:reproductor/data/sources.dart';
import 'package:reproductor/src/rust/api/library.dart';

const _songs = [
  ('La Flaca', 'Jarabe de Palo', 262000),
  ('De Música Ligera', 'Soda Stereo', 213000),
  ('Lamento Boliviano', 'Enanitos Verdes', 223000),
  ('Hotel California', 'Eagles', 391000),
  ('Clocks', 'Coldplay', 307000),
  ('La Camisa Negra (Video Oficial)', 'Juanes', 216000),
  ('Despacito', 'Luis Fonsi', 229000),
  ('Creep', 'Radiohead', 238000),
  ('Lágrimas Negras', 'Trio Matamoros', 200000),
  ('Bohemian Rhapsody - Remastered 2011', 'Queen', 354000),
];

void main() {
  test('fuentes', () async {
    final from = int.parse(Platform.environment['DESDE'] ?? '0');
    final sources = Sources();
    for (final (title, artist, ms) in _songs.skip(from).take(5)) {
      final clock = Stopwatch()..start();
      String at() =>
          '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';
      final track = Track(
        id: 1,
        path: '',
        title: title,
        artist: artist,
        album: '',
        albumArtist: '',
        genre: '',
        durationMs: ms,
        liked: false,
      );
      try {
        final found = await sources.forSong(track);
        final data = at();
        if (found.isEmpty) {
          print('$title | nada | $data');
          continue;
        }
        final e = await sources.complete(found.first);
        final art = await sources
            .cover(e.group)
            .timeout(const Duration(seconds: 40));
        print(
          '$title | ${e.title} (${e.kind.label}, ${e.year}, ${e.genre}, '
          'pista ${e.songs.first.no}) ${e.artist} | datos $data | '
          'carátula ${art == null ? 'no' : '${art.length ~/ 1024} KB'} ${at()}'
          '${discOf(e.group) == null ? ' | MusicBrainz' : ''}',
        );
      } on Object catch (e) {
        print('$title | ${e is WebException ? e.message : e} | ${at()}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
