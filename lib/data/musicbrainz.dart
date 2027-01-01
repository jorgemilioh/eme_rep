import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;

import '../app/browser.dart';
import '../app/song_names.dart';
import '../app/web.dart';
import '../src/rust/api/library.dart';
import 'edition.dart';
import 'song_data.dart';

String _credit(Object? v) =>
    [for (final a in listOf(v)) '${textOf(a['name'])}${a['joinphrase'] ?? ''}']
        .join()
        .trim();

EditionKind _kind(Json group) {
  final more = switch (group['secondary-types']) {
    final List<Object?> l => l,
    _ => const <Object?>[],
  };
  if (more.contains('Live')) return EditionKind.live;
  if (more.contains('Soundtrack')) return EditionKind.soundtrack;
  if (more.contains('Compilation')) return EditionKind.compilation;
  if (more.isNotEmpty) return EditionKind.other;
  return switch (group['primary-type']) {
    'Album' => EditionKind.album,
    'EP' => EditionKind.ep,
    'Single' => EditionKind.single,
    _ => EditionKind.other,
  };
}

/// La más votada, con mayúscula inicial.
String _genre(Object? genres) {
  final all = listOf(genres)
    ..sort((a, b) => intOf(b['count']).compareTo(intOf(a['count'])));
  final name = all.isEmpty ? '' : textOf(all.first['name']);
  return name.isEmpty ? '' : name[0].toUpperCase() + name.substring(1);
}

/// https://musicbrainz.org: base de datos abierta, sin cuenta. Carátulas de
/// https://coverartarchive.org.
class MusicBrainz implements DataSource {
  MusicBrainz({Uri? server, Uri? covers})
    : _server = server ?? Uri.parse('https://musicbrainz.org'),
      _coverServer = covers ?? Uri.parse('https://coverartarchive.org'),
      // Una consulta por segundo es su límite. Tarda en responder, y a menudo solo dice que
      // está ocupado.
      _web = Web(
        'MusicBrainz',
        gap: const Duration(milliseconds: 1100),
        tries: 12,
        lanes: 3,
        // Lo pide a las apps públicas.
        contact: Outside.home.uri(),
      ),
      // Sin límite, pero cada una tarda entre 5 y 20 segundos.
      _covers = Web(
        'Cover Art Archive',
        gap: const Duration(milliseconds: 200),
        timeout: const Duration(seconds: 30),
        lanes: 4,
      );

  final Uri _server;
  final Uri _coverServer;
  final Web _web;
  final Web _covers;

  @override
  ValueListenable<bool> get busy => _web.busy;

  Future<Json> _get(String path, Map<String, String> query) async => mapOf(
    await _web.json(
      _server.replace(
        path: '/ws/2/$path',
        queryParameters: {...query, 'fmt': 'json'},
      ),
    ),
  );

  static String _quoted(String text) =>
      '"${text.replaceAll(RegExp(r'["\\]'), ' ').trim()}"';

  @override
  Future<List<Edition>> forSong(Track track, {String? words}) async {
    if (words != null) return _loose(track, words);
    final names = namesOf(track);
    final ms = track.durationMs;
    final each = [
      for (final (i, n) in names.indexed)
        if (n.artist.isNotEmpty)
          [
            'recording:${_quoted(n.title)}',
            'artist:${_quoted(n.artist)}',
            // Con el nombre arreglado suele ser un vídeo, que dura algo más.
            if (ms > 0)
              'dur:[${max(0, ms - (i == 0 ? 5000 : 15000))} TO '
                  '${ms + (i == 0 ? 5000 : 15000)}]',
          ].join(' AND '),
    ];
    final found = each.isEmpty
        ? const <Edition>[]
        : await _songs(track, {'query': '${_any(each)} AND status:official'});
    if (found.any((e) => named(track, e.songs.first.title))) return found;
    final last = names.last;
    final loose = await _loose(track, '${last.title} ${last.artist}'.trim());
    return loose.isEmpty ? found : loose;
  }

  /// Todas las formas de buscarlo en una consulta: cada una puede tardar varios segundos.
  static String _any(List<String> ways) => ways.length == 1
      ? ways.single
      : '(${ways.map((w) => '($w)').join(' OR ')})';

  @override
  Future<List<Edition>> forRecordings(Track track, List<String> ids) =>
      _songs(track, {'query': 'rid:(${ids.join(' OR ')})'}, heard: true);

  Future<List<Edition>> _loose(Track track, String words) =>
      _songs(track, {'query': words, 'dismax': 'true'});

  Future<List<Edition>> _songs(
    Track track,
    Map<String, String> query, {
    bool heard = false,
  }) async {
    final data = await _get('recording', {...query, 'limit': '50'});
    final byGroup = <(String, String), Edition>{};
    for (final r in listOf(data['recordings'])) {
      final title = textOf(r['title']);
      final artist = _credit(r['artist-credit']);
      if (title.isEmpty) continue;
      for (final release in listOf(r['releases'])) {
        final group = mapOf(release['release-group']);
        final medium = listOf(release['media']).firstOrNull ?? const {};
        final at = listOf(medium['track']).firstOrNull ?? const {};
        final by = _credit(release['artist-credit']);
        final edition = Edition(
          id: textOf(release['id']),
          group: textOf(group['id']),
          title: textOf(release['title']),
          artist: by.isEmpty ? artist : by,
          date: textOf(release['date']),
          kind: _kind(group),
          official: release['status'] == 'Official',
          count: intOf(release['track-count']),
          heard: heard,
          songs: [
            (
              title: title,
              artist: artist,
              ms: r['length'] == null ? null : intOf(r['length']),
              disc: max(1, intOf(medium['position'])),
              // En los vinilos el número es «A4».
              no: intOf(medium['track-offset']) + (at.isEmpty ? 0 : 1),
            ),
          ],
        );
        if (edition.group.isEmpty) continue;
        final key = (edition.group, bare(title));
        final before = byGroup[key];
        // La primera, sin contar las promocionales: saldrían detrás de los recopilatorios.
        if (before == null ||
            (edition.official == before.official
                ? byDate(edition.date, before.date) < 0
                : edition.official)) {
          byGroup[key] = edition;
        }
      }
    }
    return rankedForSong(byGroup.values, track);
  }

  @override
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words}) async {
    final album = tracks.first.album;
    final by = albumArtistOf(tracks);
    Future<List<Json>> ask(Map<String, String> query) async =>
        listOf((await _get('release', {...query, 'limit': '50'}))['releases']);
    var releases = const <Json>[];
    if (words != null) {
      releases = await ask({'query': words, 'dismax': 'true'});
    } else {
      releases = await ask({
        'query': _any([
          for (final (title, artist) in {
            (album, by),
            (cleaned(album), mainArtist(by)),
          })
            [
              'release:${_quoted(title)}',
              if (artist.isNotEmpty) 'artist:${_quoted(artist)}',
            ].join(' AND '),
        ]),
      });
    }
    // De cada disco, una edición por número de canciones: las demás solo cambian de país.
    final seen = <(String, int)>{};
    return rankedForAlbum([
      for (final r in releases)
        Edition(
          id: textOf(r['id']),
          group: textOf(mapOf(r['release-group'])['id']),
          title: textOf(r['title']),
          artist: _credit(r['artist-credit']),
          date: textOf(r['date']),
          kind: _kind(mapOf(r['release-group'])),
          official: r['status'] == 'Official',
          count: intOf(r['track-count']),
        ),
    ], tracks).where((e) => seen.add((e.group, e.count))).toList();
  }

  @override
  Future<Edition> complete(Edition e) async {
    final alone = e.songs.isNotEmpty;
    final data = alone
        ? const <String, Object?>{}
        : await _get('release/${e.id}', {
            'inc': 'recordings+artist-credits+release-groups+genres',
          });
    final group = alone
        ? await _get('release-group/${e.group}', {'inc': 'genres'})
        : mapOf(data['release-group']);
    // El año es el del disco, no el de una reedición.
    final first = textOf(group['first-release-date']);
    return Edition(
      id: e.id,
      group: e.group,
      title: e.title,
      artist: e.artist,
      date: first.isEmpty ? e.date : first,
      kind: e.kind,
      official: e.official,
      count: e.count,
      genre: _genre(group['genres']),
      heard: e.heard,
      songs: alone
          ? e.songs
          : [
              for (final m in listOf(data['media']))
                for (final t in listOf(m['tracks']))
                  (
                    title: textOf(t['title']),
                    artist: _credit(t['artist-credit']),
                    ms: t['length'] == null ? null : intOf(t['length']),
                    disc: intOf(m['position']),
                    no: intOf(t['position']),
                  ),
            ],
    );
  }

  Uri _front(String group, int px) =>
      _coverServer.replace(path: '/release-group/$group/front-$px');

  @override
  Future<bool> hasCover(String group) => _covers.exists(_front(group, 1200));

  /// El disco de ese nombre, o `null` si no lo conoce.
  Future<String?> groupOf(({String artist, String title}) disc) async {
    final data = await _get('release-group', {
      'query':
          'releasegroup:${_quoted(disc.title)} AND '
          'artist:${_quoted(mainArtist(disc.artist))}',
      'limit': '10',
    });
    for (final g in listOf(data['release-groups'])) {
      if (bare(textOf(g['title'])) == bare(disc.title)) return textOf(g['id']);
    }
    return null;
  }

  @override
  Future<Uint8List?> cover(String group) async {
    WebException? failed;
    // No todas están en todos los tamaños.
    for (final px in [1200, 500]) {
      try {
        final found = await _covers.bytes(_front(group, px), limit: 20 << 20);
        if (found != null) return Uint8List.fromList(found);
      } on WebException catch (e) {
        failed = e;
      }
    }
    if (failed != null) throw failed;
    return null;
  }
}
