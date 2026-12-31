import 'dart:async';
import 'dart:isolate';

import 'package:yaml/yaml.dart';

import '../app/song_names.dart';
import '../app/web.dart';
import '../data/song_data.dart';
import '../src/rust/api/library.dart';

/// Una letra ocupa unos pocos kB. Lo que pase de aquí no lo es.
const _most = 256 * 1024;

/// Una letra encontrada.
class FoundLyrics {
  const FoundLyrics({
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.instrumental,
    required this.text,
    required this.synced,
    required this.byWord,
  });

  /// `null` si no trae letra ni dice que sea instrumental. Sin [words], solo por líneas.
  static FoundLyrics? read(Object? data, {bool words = true}) {
    if (data is! Map<String, Object?>) return null;
    String field(String key) => switch (data[key]) {
      final String s => s.trim(),
      _ => '',
    };
    final timed = words && data['hasWordSync'] == true
        ? wordsToLrc(field('lyricsfile'))
        : null;
    final synced = timed ?? field('syncedLyrics');
    final text = synced.isEmpty ? field('plainLyrics') : synced;
    final instrumental = data['instrumental'] == true;
    if (text.isEmpty && !instrumental || text.length > _most) return null;
    return FoundLyrics(
      title: field('trackName'),
      artist: field('artistName'),
      album: field('albumName'),
      duration: Duration(
        milliseconds: switch (data['duration']) {
          final num n when n.isFinite => (n * 1000).round(),
          _ => 0,
        },
      ),
      instrumental: instrumental,
      text: text,
      synced: synced.isNotEmpty,
      byWord: timed != null,
    );
  }

  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final bool instrumental;

  /// En LRC, o el texto solo.
  final String text;
  final bool synced;
  final bool byWord;

  /// Cuánto dura de más respecto a la canción.
  Duration beyond(Track track) =>
      duration - Duration(milliseconds: track.durationMs);
}

/// De «Lyricsfile», el YAML de LRCLIB, a LRC con marcas por palabra. `null` si no se entiende.
String? wordsToLrc(String source) {
  String stamp(int ms) {
    final two = '${ms ~/ 1000 % 60}'.padLeft(2, '0');
    return '${'${ms ~/ 60000}'.padLeft(2, '0')}:$two.'
        '${'${ms % 1000}'.padLeft(3, '0')}';
  }

  // En YAML un texto puede ser una lista que se repite a sí misma: escrita, serían gigas.
  String text(YamlMap of) => switch (of['text']) {
    List<Object?>() || Map<Object?, Object?>() => throw const FormatException(),
    final v => '${v ?? ''}',
  };

  if (source.length > 2 * _most) return null;
  // Un silencio largo deja la pantalla sin línea resaltada.
  const silence = 3000;
  try {
    final lines = (loadYaml(source) as YamlMap)['lines'] as YamlList;
    final out = StringBuffer();
    int? ended;
    for (final line in lines.cast<YamlMap>()) {
      final start = line['start_ms'] as int?;
      if (start == null) continue;
      if (ended != null && start - ended >= silence) {
        out.writeln('[${stamp(ended)}]');
      }
      ended = line['end_ms'] as int?;
      out.write('[${stamp(start)}]');
      final words = line['words'] as YamlList?;
      if (words == null || words.isEmpty) {
        out.writeln(text(line).replaceAll('\n', ' '));
        continue;
      }
      for (final word in words.cast<YamlMap>()) {
        out.write('<${stamp(word['start_ms'] as int)}>${text(word)}');
        if (out.length > _most) return null;
      }
      out.writeln();
    }
    return out.isEmpty ? null : '$out';
  } on Object {
    // Es de fuera: puede traer cualquier cosa. Queda la letra por líneas.
    return null;
  }
}

void _read((SendPort, List<Object?>) job) =>
    Isolate.exit(job.$1, [for (final one in job.$2) ?FoundLyrics.read(one)]);

/// Las que traiga una respuesta. Las escribe cualquiera, y alguna puede venir hecha para bloquear
/// la app: se leen aparte y, si tardan de más, se dejan los tiempos por palabra.
Future<List<FoundLyrics>> _readAside(List<Object?> data) async {
  final answer = ReceivePort();
  final worker = await Isolate.spawn(_read, (
    answer.sendPort,
    data,
  ), onError: answer.sendPort);
  try {
    final got = await answer.first.timeout(const Duration(seconds: 5));
    if (got is List<FoundLyrics>) return got;
  } on TimeoutException {
    worker.kill(priority: Isolate.immediate);
  }
  return [for (final one in data) ?FoundLyrics.read(one, words: false)];
}

/// https://lrclib.net: letras abiertas, sin cuenta ni clave.
class Lrclib {
  Lrclib({Uri? server})
    : _server = server ?? Uri.parse('https://lrclib.net'),
      _web = Web('LRCLIB', gap: const Duration(milliseconds: 300));

  final Uri _server;
  final Web _web;

  Uri _url(String path, Map<String, String> query) =>
      _server.replace(path: path, queryParameters: query);

  /// Sin estos datos la coincidencia no es de fiar.
  static bool canMatch(Track track) {
    final seconds = (track.durationMs / 1000).round();
    return seconds >= 1 && seconds <= 3600 && _names(track).isNotEmpty;
  }

  static List<Named> _names(Track track) => [
    for (final n in namesOf(track))
      if (n.artist.isNotEmpty) n,
  ];

  /// Lo que se busca para una canción, sin añadidos como «(Remastered 2011)».
  static String wordsFor(Track track) {
    final (:title, :artist) = namesOf(track).last;
    final short = title.replaceAll(RegExp(r'[(\[][^)\]]*[)\]]'), '').trim();
    return '${short.isEmpty ? title : short} $artist'.trim();
  }

  /// La de esta misma grabación: mismo título y artista, y dura lo mismo (±2 s). Si no está con
  /// el nombre que tiene, se prueba sin lo que le sobra y con algo más de margen (±5 s).
  Future<FoundLyrics?> exact(Track track) async {
    if (!canMatch(track)) return null;
    final names = _names(track);
    for (final n in names) {
      // Sin el álbum: la misma grabación puede venir en un recopilatorio.
      final data = await _web.json(
        _url('/api/get', {
          'track_name': n.title,
          'artist_name': n.artist,
          'duration': '${(track.durationMs / 1000).round()}',
        }),
      );
      final found = (await _readAside([data])).firstOrNull;
      if (found != null) return found;
    }
    final (:title, :artist) = names.last;
    final near = await _ask({
      'track_name': title,
      'artist_name': artist,
    }, track);
    return near
        .where(
          (f) =>
              f.synced &&
              f.beyond(track).inMilliseconds.abs() <= 5000 &&
              bare(f.title) == bare(title) &&
              bare(mainArtist(f.artist)) == bare(artist),
        )
        .firstOrNull;
  }

  /// Las que se parecen, primero las que duran como la canción.
  Future<List<FoundLyrics>> search(String words, Track track) async {
    final found = await _ask({'q': words}, track);
    if (found.isNotEmpty || words != wordsFor(track)) return found;
    // Con el título solo: el artista puede estar mal o escrito de otra forma.
    final title = namesOf(track).last.title;
    return title == words ? found : _ask({'q': title}, track);
  }

  Future<List<FoundLyrics>> _ask(Map<String, String> query, Track track) async {
    final data = await _web.json(_url('/api/search', query));
    final all = await _readAside(data is List ? data : const []);
    final found = all.where((f) => f.text.isNotEmpty).toList();
    // De dos en dos segundos: entre las que casan, mejor la que siga la canción.
    int far(FoundLyrics f) => f.beyond(track).inMilliseconds.abs() ~/ 2000;
    int rank(FoundLyrics f) => f.byWord
        ? 0
        : f.synced
        ? 1
        : 2;
    final order = {for (final (i, f) in found.indexed) f: i};
    return found..sort((a, b) {
      final by = far(a).compareTo(far(b));
      if (by != 0) return by;
      final kind = rank(a).compareTo(rank(b));
      return kind != 0 ? kind : order[a]!.compareTo(order[b]!);
    });
  }
}
