import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;

import '../app/song_names.dart';
import '../src/rust/api/library.dart';
import 'song_data.dart';

/// De dónde salen los datos y las carátulas.
abstract interface class DataSource {
  /// Si se está esperando a un servicio que no da abasto.
  ValueListenable<bool> get busy;

  /// Los discos en los que sale esta canción, primero el más probable.
  Future<List<Edition>> forSong(Track track, {String? words});

  /// Las ediciones de un álbum, primero la más probable.
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words});

  /// Los discos en los que salen esas grabaciones de MusicBrainz.
  Future<List<Edition>> forRecordings(Track track, List<String> ids);

  /// Lo que falta de una edición: las canciones de un álbum, el género y el año del disco.
  Future<Edition> complete(Edition e);

  /// Si el disco tiene portada. Bajarla tarda mucho más que preguntarlo.
  Future<bool> hasCover(String group);

  /// La portada del disco, o `null` si no tiene.
  Future<Uint8List?> cover(String group);
}

/// [Edition.group] de un disco que no viene de MusicBrainz.
String discKey(String artist, String title) => jsonEncode([artist, title]);

/// Lo contrario de [discKey]. `null` si es de MusicBrainz.
({String artist, String title})? discOf(String group) {
  if (!group.startsWith('[')) return null;
  final parts = jsonDecode(group) as List<Object?>;
  return (artist: parts[0]! as String, title: parts[1]! as String);
}

/// Una canción dentro de una edición.
typedef Song = ({String title, String artist, int? ms, int disc, int no});

/// Un disco encontrado. De una canción suelta, solo trae esa canción.
class Edition {
  const Edition({
    required this.id,
    required this.group,
    required this.title,
    required this.artist,
    required this.date,
    required this.kind,
    required this.official,
    required this.count,
    this.genre = '',
    this.songs = const [],
    this.heard = false,
  });

  final String id;

  /// El disco, sin distinguir ediciones.
  final String group;
  final String title;
  final String artist;

  /// `1973-03-24`, `1973` o vacío.
  final String date;
  final EditionKind kind;
  final bool official;
  final int count;
  final String genre;
  final List<Song> songs;

  /// Encontrado por cómo suena, y no por el nombre.
  final bool heard;

  /// Si una canción suelta tiene el título y el artista de [track].
  bool matches(Track track) =>
      named(track, songs.first.title) && _byArtist(track);

  bool _byArtist(Track track) {
    final by = songs.first.artist;
    return bare(by) == bare(track.artist) ||
        namesOf(track)
            .any((n) => n.artist.isNotEmpty && sameArtist(n.artist, by));
  }

  /// Si es el álbum de [tracks] y caben todas.
  bool holds(List<Track> tracks) {
    final by = albumArtistOf(tracks);
    return bare(title) == bare(tracks.first.album) &&
        sameArtist(artist, by) &&
        by.isNotEmpty &&
        count >= _need(tracks);
  }

  String get year => date.length < 4 ? '' : date.substring(0, 4);
}

/// De más a menos probable que sea el disco de una canción suelta.
enum EditionKind {
  album('Álbum'),
  ep('EP'),
  single('Sencillo'),
  soundtrack('Banda sonora'),
  other('Otro'),
  compilation('Recopilatorio'),
  live('En directo');

  const EditionKind(this.label);

  final String label;
}

/// Primero las fechas conocidas y más antiguas.
int byDate(String a, String b) =>
    a.isEmpty || b.isEmpty ? b.length.compareTo(a.length) : a.compareTo(b);

/// Primero el disco más probable de una canción suelta.
List<Edition> rankedForSong(Iterable<Edition> all, Track t) {
  final title = folded(tidied(t.title));
  // Cuanto menor, mejor.
  return _sorted(all, (e) {
    final song = e.songs.first;
    return [
      named(t, song.title) ? 0 : 1,
      t.artist.isEmpty || e._byArtist(t) ? 0 : 1,
      ((song.ms ?? t.durationMs + 20000) - t.durationMs).abs() ~/ 4000,
      // Antes la misma versión que otra, como una en directo o una remezcla.
      folded(tidied(song.title)) == title ? 0 : 1,
      t.album.isEmpty || bare(e.title) == bare(t.album) ? 0 : 1,
      e.official ? 0 : 1,
      // Antes el disco de quien la canta que uno de varios artistas.
      sameArtist(e.artist, song.artist) ? 0 : 1,
      e.kind.index,
    ];
  });
}

/// Cuántas canciones tiene que tener el disco de [tracks].
int _need(List<Track> tracks) =>
    tracks.map((t) => t.trackNo ?? 0).fold(tracks.length, max);

/// Primero la edición más probable de un álbum.
List<Edition> rankedForAlbum(Iterable<Edition> all, List<Track> tracks) {
  final album = tracks.first.album;
  final by = albumArtistOf(tracks);
  final need = _need(tracks);
  return _sorted(
    all,
    (e) => [
      bare(e.title) == bare(album) ? 0 : 1,
      by.isEmpty || sameArtist(e.artist, by) ? 0 : 1,
      e.count >= need ? 0 : 1,
      (e.count - need).abs(),
      e.official ? 0 : 1,
    ],
  );
}

List<Edition> _sorted(Iterable<Edition> all, List<int> Function(Edition) rank) {
  final ranked = [for (final (i, e) in all.indexed) (rank(e), i, e)];
  ranked.sort((a, b) {
    for (final (i, r) in a.$1.indexed) {
      final by = r.compareTo(b.$1[i]);
      if (by != 0) return by;
    }
    final by = byDate(a.$3.date, b.$3.date);
    // Lo demás, como venía.
    return by != 0 ? by : a.$2.compareTo(b.$2);
  });
  return [for (final (_, _, e) in ranked) e];
}

final _article = RegExp(r'^(the|los|las|el|la)\s+', caseSensitive: false);

/// Si el primero de los artistas es el mismo, con o sin su artículo.
bool sameArtist(String a, String b) {
  String main(String s) => bare(mainArtist(s).replaceFirst(_article, ''));
  return main(a) == main(b);
}

/// Si [artist] no es nadie en concreto.
bool isVarious(String artist) => const {
  'variosartistas',
  'variousartists',
  'varios',
  'variosinterpretes',
}.contains(bare(artist));

/// El artista de un disco: el suyo o, si no lo dice, el que comparten sus canciones.
String albumArtistOf(List<Track> tracks) {
  final own = {for (final t in tracks) t.albumArtist}..remove('');
  if (own.length == 1) return own.single;
  final all = {for (final t in tracks) t.artist}..remove('');
  return all.length == 1 ? all.single : '';
}

/// Reparte lo de [edition], ya completa, entre [tracks].
Proposal propose(List<Track> tracks, Edition edition) {
  final alone = tracks.length == 1;
  final left = [...edition.songs];
  final chosen = <int, Song>{};

  int apart(Track t, Song s) =>
      s.ms == null || t.durationMs == 0 ? 10000 : (s.ms! - t.durationMs).abs();
  // Primero las que coinciden en el título; las demás, por su número y su duración.
  for (final byTitle in [true, false]) {
    for (final t in tracks) {
      if (chosen.containsKey(t.id)) continue;
      final fits = left.where((s) {
        if (byTitle) return bare(s.title) == bare(t.title);
        return s.no == t.trackNo &&
            s.disc == (t.discNo ?? 1) &&
            apart(t, s) <= 5000;
      }).toList();
      if (fits.isEmpty) continue;
      fits.sort((a, b) {
        final same = (b.no == t.trackNo ? 1 : 0) - (a.no == t.trackNo ? 1 : 0);
        return same != 0 ? same : apart(t, a).compareTo(apart(t, b));
      });
      chosen[t.id] = fits.first;
      left.remove(fits.first);
    }
  }
  // Una sola canción elegida a mano vale aunque se llame de otra forma.
  if (alone && edition.songs.length == 1) {
    chosen[tracks.first.id] = edition.songs.first;
  }

  final discs = edition.songs.map((s) => s.disc).fold(1, max);
  final by = albumArtistOf(tracks);
  final album = tracks.first.album;
  return Proposal(
    group: edition.group,
    heard: edition.heard,
    sure:
        (album.isEmpty || bare(edition.title) == bare(album)) &&
        (by.isEmpty ? !alone : bare(edition.artist) == bare(by)) &&
        tracks.every((t) {
          final s = chosen[t.id];
          return s != null &&
              bare(s.title) == bare(t.title) &&
              apart(t, s) <= 5000 &&
              (t.artist.isEmpty || bare(s.artist) == bare(t.artist));
        }),
    values: {
      for (final t in tracks)
        t.id: {
          Field.album: edition.title,
          Field.albumArtist: edition.artist,
          Field.year: edition.year,
          Field.genre: edition.genre,
          if (chosen[t.id] case final s?) ...{
            Field.title: s.title,
            Field.artist: s.artist,
            if (s.no > 0) Field.trackNo: '${s.no}',
            if (discs > 1) Field.discNo: '${s.disc}',
          },
        },
    },
  );
}
