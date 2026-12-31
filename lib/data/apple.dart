import '../app/song_names.dart';
import '../app/web.dart';
import '../src/rust/api/library.dart';
import 'edition.dart';
import 'song_data.dart';

final _single = RegExp(r'\s-\s(Single|EP)$', caseSensitive: false);
final _live = RegExp(
  r'\b(live|en vivo|en directo|en concierto|in concert|unplugged)\b',
  caseSensitive: false,
);
final _film = RegExp(
  r'\b(soundtrack|motion picture|banda sonora)\b',
  caseSensitive: false,
);
final _best = RegExp(
  r'(\b(greatest hits|best of|lo mejor|the essential|anthology|antolog[ií]a|'
  r'collection|colecci[oó]n)\b|[ée]xitos\b)',
  caseSensitive: false,
);

/// El catálogo de Apple Music, sin cuenta. Solo para los datos: sus carátulas no se pueden usar.
class Apple {
  Apple({Uri? server})
    : _server = server ?? Uri.parse('https://itunes.apple.com'),
      // Unas 20 consultas por minuto. Si se niega, no se insiste: están las demás fuentes.
      _web = Web(
        'Apple Music',
        gap: const Duration(seconds: 3),
        burst: 8,
        tries: 1,
        timeout: const Duration(seconds: 8),
        rest: const Duration(seconds: 30),
        refusals: const {403, 429, 503},
        // Con toda la biblioteca se tarda menos esperando el turno que preguntando a otro.
        patience: const Duration(seconds: 13),
        lanes: 4,
      );

  final Uri _server;
  final Web _web;

  /// La tienda, que decide también el idioma de los géneros.
  static const _shop = 'ES';

  Future<List<Json>> _get(String path, Map<String, String> query) async =>
      listOf(
        mapOf(
          await _web.json(
            _server.replace(
              path: path,
              queryParameters: {...query, 'country': _shop},
            ),
          ),
        )['results'],
      );

  Future<List<Json>> _search(String words, String what) => _get('/search', {
    'term': words,
    'media': 'music',
    'entity': what,
    'limit': '50',
  });

  /// Los discos en los que sale esta canción, primero el más probable.
  Future<List<Edition>> forSong(Track track, {String? words}) async {
    final names = namesOf(track);
    var found = const <Edition>[];
    for (final way in [
      if (words != null)
        words
      else
        for (final n in names.length > 1 ? names.skip(1) : names)
          '${n.title} ${n.artist}'.trim(),
    ]) {
      found = _songs(await _search(way, 'song'));
      if (words != null || found.any((e) => e.matches(track))) break;
    }
    final same = [...found.where((e) => e.matches(track))];
    // El disco de verdad se sabe al completarlos: una caja repite el nombre de los que lleva.
    final seen = <(String, String)>{};
    return [
      for (final e in rankedForSong(
        await _dated(words == null && same.isNotEmpty ? same : found),
        track,
      ))
        if (seen.add((folded(e.title), folded(e.songs.first.title)))) e,
    ];
  }

  static List<Edition> _songs(List<Json> results) => [
    for (final r in _plainest(results))
      if (r['kind'] == 'song' && textOf(r['trackName']).isNotEmpty)
        _edition(
          r,
          artist: textOf(r['collectionArtistName'] ?? r['artistName']),
          // La fecha es la de la canción, que no siempre es la del disco.
          date: '',
          songs: [_song(r)],
        ),
  ];

  /// Primero las ediciones con el nombre más corto: a igualdad de todo lo demás, la normal antes
  /// que la de lujo.
  static List<Json> _plainest(List<Json> results) =>
      [
        for (final r in results)
          if (textOf(r['collectionName']).isNotEmpty) r,
      ]..sort(
        (a, b) =>
            textOf(a['collectionName']).length
                .compareTo(textOf(b['collectionName']).length),
      );

  static Song _song(Json r) => (
    title: tidied(textOf(r['trackName'])),
    artist: textOf(r['artistName']),
    ms: r['trackTimeMillis'] == null ? null : intOf(r['trackTimeMillis']),
    disc: intOf(r['discNumber']),
    no: intOf(r['trackNumber']),
  );

  static Edition _edition(
    Json r, {
    required String artist,
    required String date,
    List<Song> songs = const [],
  }) {
    final full = textOf(r['collectionName']);
    final title = tidied(full.replaceFirst(_single, ''));
    final genre = textOf(r['primaryGenreName']);
    return Edition(
      id: '${intOf(r['collectionId'])}',
      group: discKey(artist, title),
      title: title,
      artist: artist,
      date: date,
      kind: _kind(full, artist),
      official: true,
      count: intOf(r['trackCount']),
      genre: bare(genre) == 'musica' ? '' : genre,
      songs: songs,
    );
  }

  static EditionKind _kind(String title, String artist) {
    final end = _single.firstMatch(title)?[1]?.toLowerCase();
    if (_live.hasMatch(title)) return EditionKind.live;
    if (_film.hasMatch(title)) return EditionKind.soundtrack;
    if (_best.hasMatch(title) || isVarious(artist)) {
      return EditionKind.compilation;
    }
    return switch (end) {
      'single' => EditionKind.single,
      'ep' => EditionKind.ep,
      _ => EditionKind.album,
    };
  }

  /// Con la fecha y el artista de cada disco, que no vienen con sus canciones: el original es el
  /// más antiguo.
  Future<List<Edition>> _dated(List<Edition> all) async {
    if (all.isEmpty) return all;
    final List<Json> discs;
    try {
      discs = await _get('/lookup', {
        'id': {for (final e in all) e.id}.join(','),
      });
    } on WebException {
      // Se puede elegir igual, aunque con menos acierto.
      return all;
    }
    final byId = {for (final r in discs) '${intOf(r['collectionId'])}': r};
    return [
      for (final e in all)
        if (byId[e.id] case final r?)
          _edition(
            {...r, 'primaryGenreName': e.genre},
            artist: textOf(r['artistName']),
            date: textOf(r['releaseDate']),
            songs: e.songs,
          )
        else
          e,
    ];
  }

  /// Las ediciones de un álbum, primero la más probable.
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words}) async {
    final by = albumArtistOf(tracks);
    final found = await _search(
      words ?? '${cleaned(tracks.first.album)} ${mainArtist(by)}'.trim(),
      'album',
    );
    final seen = <(String, String, int)>{};
    return [
      for (final e in rankedForAlbum([
        for (final r in _plainest(found))
          _edition(
            r,
            artist: textOf(r['artistName']),
            date: textOf(r['releaseDate']),
          ),
      ], tracks))
        if (seen.add((folded(e.title), folded(e.artist), e.count))) e,
    ];
  }

  /// Las canciones de un álbum. De una suelta ya se sabe todo.
  Future<Edition> complete(Edition e) async {
    if (e.songs.isNotEmpty) return e;
    final all = await _get('/lookup', {
      'id': e.id,
      'entity': 'song',
      'limit': '200',
    });
    return Edition(
      id: e.id,
      group: e.group,
      title: e.title,
      artist: e.artist,
      date: e.date,
      kind: e.kind,
      official: e.official,
      count: e.count,
      genre: e.genre,
      songs: [
        for (final r in all)
          if (r['kind'] == 'song' && textOf(r['trackName']).isNotEmpty)
            _song(r),
      ],
    );
  }
}
