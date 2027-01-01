import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/version.dart';
import 'package:reproductor/app/song_names.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/data/apple.dart';
import 'package:reproductor/data/audiodb.dart';
import 'package:reproductor/data/edition.dart';
import 'package:reproductor/data/musicbrainz.dart';
import 'package:reproductor/data/song_data.dart';
import 'package:reproductor/data/sources.dart';
import 'package:reproductor/src/rust/api/library.dart';

Track song(
  int id,
  String title, {
  String artist = 'Ana Lago',
  String album = '',
  int? no,
  int ms = 200000,
}) => Track(
  id: id,
  path: '/m/$id.mp3',
  title: title,
  artist: artist,
  album: album,
  albumArtist: '',
  genre: '',
  trackNo: no,
  durationMs: ms,
  liked: false,
);

const _group = '358fe206-e1e9-3305-bccd-89205772e655';

void main() {
  late HttpServer server;
  late Uri here;
  late Sources sources;
  final asked = <Uri>[];

  /// Cómo se presenta la app en cada ruta.
  final agents = <String, String?>{};

  /// Por servicio: cada uno tiene su ruta. Un número es un error, y `null`, que no existe.
  late Object? Function(Uri) apple;
  late Object? Function(Uri) audioDb;
  late Object? Function(Uri) brainz;
  late Object? Function(Uri) archive;

  setUp(() async {
    asked.clear();
    apple = (_) => {'results': <Object?>[]};
    audioDb = (_) => {'album': null};
    brainz = (_) => <String, Object?>{};
    archive = (_) => null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      asked.add(r.uri);
      agents[r.uri.path] = r.headers.value('user-agent');
      final path = r.uri.path;
      final data = switch (path) {
        '/search' || '/lookup' => apple(r.uri),
        _ when path.startsWith('/api/') => audioDb(r.uri),
        _ when path.startsWith('/ws/') => brainz(r.uri),
        _ => archive(r.uri),
      };
      if (data is int) r.response.statusCode = data;
      if (data == null) r.response.statusCode = 404;
      r.response.add(utf8.encode(jsonEncode(data)));
      unawaited(r.response.close());
    });
    here = Uri.parse('http://127.0.0.1:${server.port}');
    sources = Sources(
      brainz: MusicBrainz(server: here, covers: here),
      apple: Apple(server: here),
      covers: AudioDb(server: here),
    );
  });
  tearDown(() => server.close(force: true));

  List<String> paths() => [for (final a in asked) a.path];

  Map<String, Object?> inShop(
    int id,
    String album, {
    String title = 'Mareas',
    String? by,
    int ms = 200500,
    int no = 4,
  }) => {
    'wrapperType': 'track',
    'kind': 'song',
    'collectionId': id,
    'trackName': title,
    'artistName': 'Ana Lago',
    'collectionName': album,
    'collectionArtistName': ?by,
    'releaseDate': '1988-01-01T12:00:00Z',
    'trackTimeMillis': ms,
    'trackNumber': no,
    'discNumber': 1,
    'trackCount': 12,
    'primaryGenreName': 'Pop en español',
  };
  Map<String, Object?> disc(
    int id,
    String name,
    String date, {
    String by = 'Ana Lago',
    int count = 12,
  }) => {
    'wrapperType': 'collection',
    'collectionId': id,
    'artistName': by,
    'collectionName': name,
    'releaseDate': '${date}T08:00:00Z',
    'trackCount': count,
    'primaryGenreName': 'Pop',
  };

  test('quita del nombre lo que añaden las tiendas, y nada más', () {
    expect(tidied('Costa (Deluxe Edition)'), 'Costa');
    expect(tidied('Mareas - Remastered 2011'), 'Mareas');
    expect(tidied('Mareas [2009 Remaster]'), 'Mareas');
    for (final same in ['Mareas (feat. Iris)', "Costa (Ana's Version)"]) {
      expect(tidied(same), same);
    }
  });

  test('de una canción, el disco original antes que los demás', () async {
    apple = (u) => {
      'results': u.path == '/lookup'
          ? [
              disc(1, '25 años', '2026-11-06'),
              disc(2, 'Costa', '2004-08-26'),
              disc(7, 'Todos los discos', '2013-04-01', count: 59),
              disc(3, 'Mareas - Single', '2003-06-01'),
              disc(4, 'Fiesta', '1999-01-01', by: 'Varios Artistas'),
            ]
          : [
              inShop(1, '25 años', no: 7),
              inShop(5, 'Costa (Edición Deluxe)'),
              // Una caja, con el nombre del disco que lleva dentro.
              inShop(7, 'Costa'),
              inShop(2, 'Costa'),
              inShop(3, 'Mareas - Single', no: 1),
              inShop(4, 'Fiesta', by: 'Varios Artistas'),
              inShop(6, 'MTV Unplugged', title: 'Mareas (Live)', ms: 226000),
              {'kind': 'song', 'trackName': 3},
              'basura',
            ],
    };
    final track = song(1, 'Mareas');
    final found = await sources.forSong(track);
    expect(
      [for (final e in found) (e.title, e.year, e.kind)],
      [
        ('Costa', '2004', EditionKind.album),
        ('Todos los discos', '2013', EditionKind.album),
        ('25 años', '2026', EditionKind.album),
        ('Mareas', '2003', EditionKind.single),
        ('Fiesta', '1999', EditionKind.compilation),
        ('MTV Unplugged', '', EditionKind.live),
      ],
    );
    // Con eso basta: a MusicBrainz ni se le pregunta.
    expect(paths(), ['/search', '/lookup']);
    expect(asked.first.queryParameters['term'], 'Mareas Ana Lago');
    final values = propose([track], await sources.complete(found.first));
    expect(values.values[1], {
      Field.album: 'Costa',
      Field.albumArtist: 'Ana Lago',
      Field.year: '2004',
      Field.genre: 'Pop en español',
      Field.title: 'Mareas',
      Field.artist: 'Ana Lago',
      Field.trackNo: '4',
    });
    expect(asked, hasLength(2));
  });

  Object? inBrainz(Uri _) => {
    'recordings': [
      {
        'title': 'Mareas',
        'length': 200000,
        'artist-credit': [
          {'name': 'Ana Lago'},
        ],
        'releases': [
          {
            'id': 'r',
            'title': 'Costa',
            'status': 'Official',
            'date': '2004',
            'release-group': {'id': _group, 'primary-type': 'Album'},
          },
        ],
      },
    ],
  };

  test('lo que Apple no tiene o no responde lo busca en MusicBrainz', () async {
    brainz = inBrainz;
    for (final said in [
      {
        'results': [inShop(1, 'Otra', title: 'Otra cosa')],
      },
      403,
    ]) {
      apple = (_) => said;
      final found = await sources.forSong(song(1, 'Mareas'));
      expect(found.first.group, _group);
      expect(sources.busy.value, isFalse);
    }
    // Si fallan los dos, se dice.
    brainz = (_) => 500;
    await expectLater(
      sources.forSong(song(1, 'Mareas')),
      throwsA(isA<WebException>()),
    );
  });

  test('solo MusicBrainz recibe dónde escribir al autor', () async {
    brainz = inBrainz;
    apple = (_) => 403;
    final found = await sources.forSong(song(1, 'Mareas'));
    await sources.cover(found.first.group);
    const plain = 'Reproductor/$appVersion';
    for (final MapEntry(key: path, value: said) in agents.entries) {
      expect(
        said,
        path.startsWith('/ws/')
            ? '$plain ( https://github.com/jorgemilioh/eme_rep )'
            : plain,
        reason: path,
      );
    }
    expect(agents.keys.any((p) => p.startsWith('/ws/')), isTrue);
    expect(agents.keys.any((p) => !p.startsWith('/ws/')), isTrue);
  });

  test('si Apple solo tiene otra versión, mejor la de MusicBrainz', () async {
    brainz = inBrainz;
    for (final other in [
      inShop(1, 'Mareas - EP', title: 'Mareas (Acoustic)', ms: 226000),
      inShop(1, 'Fiesta', by: 'Varios Artistas'),
    ]) {
      apple = (u) => {
        'results': [
          if (u.path == '/search')
            other
          else
            disc(
              1,
              '${other['collectionName']}',
              '2001-01-01',
              by: '${other['collectionArtistName'] ?? 'Ana Lago'}',
            ),
        ],
      };
      final found = await sources.forSong(song(1, 'Mareas'));
      expect(found.first.group, _group);
    }
    // Sin MusicBrainz, es lo que hay.
    brainz = (_) => 500;
    expect(await sources.forSong(song(1, 'Mareas')), hasLength(1));
  });

  test('el artículo del nombre no lo hace otro artista', () {
    expect(sameArtist('Enanitos Verdes', 'Los Enanitos Verdes'), isTrue);
    expect(sameArtist('The Beatles', 'Beatles & Amigos'), isTrue);
    expect(sameArtist('La Quinta', 'Quinto'), isFalse);
  });

  test('con palabras propias enseña lo de los dos, sin repetir', () async {
    brainz = inBrainz;
    apple = (u) => {
      'results': u.path == '/lookup'
          ? [disc(2, 'Costa', '2004-08-26'), disc(3, 'Lejos', '2010-01-01')]
          : [inShop(2, 'Costa'), inShop(3, 'Lejos')],
    };
    final found = await sources.forSong(song(1, 'x'), words: 'mareas');
    expect([for (final e in found) e.title], ['Costa', 'Lejos']);
    expect(asked.first.queryParameters['term'], 'mareas');

    // Si MusicBrainz falla, vale lo de Apple.
    brainz = (_) => 500;
    expect(await sources.forSong(song(1, 'x'), words: 'mareas'), hasLength(2));
  });

  test('un álbum, con sus canciones', () async {
    apple = (u) => {
      'results': u.path == '/lookup'
          ? [
              disc(2, 'Costa', '2004-08-26', count: 2),
              inShop(2, 'Costa', no: 1),
              inShop(2, 'Costa', title: 'Faro (Remastered)', no: 2),
            ]
          : [
              disc(9, 'Costa', '2005-01-01', count: 19),
              disc(2, 'Costa', '2004-08-26', count: 2),
            ],
    };
    final tracks = [
      song(1, 'Mareas', album: 'Costa'),
      song(2, 'Faro', album: 'Costa'),
    ];
    final best = (await sources.forAlbum(tracks)).first;
    expect((best.id, best.count), ('2', 2));
    final found = propose(tracks, await sources.complete(best));
    expect(found.sure, isTrue);
    expect(found.values[2]![Field.title], 'Faro');
    expect(found.values[2]![Field.trackNo], '2');
    expect(asked.last.queryParameters, containsPair('entity', 'song'));
    expect(paths(), everyElement(isNot(startsWith('/ws/'))));
  });

  group('la carátula', () {
    final costa = discKey('Ana Lago', 'Costa');
    Map<String, Object?> sleeve({String? art, String id = _group}) => {
      'album': [
        {'strAlbum': 'Costa', 'strArtist': 'Otra', 'strAlbumThumb': '$here/no'},
        {
          'strAlbum': 'Costa',
          'strArtist': 'Ana Lago',
          'strAlbumThumb': ?art,
          'strMusicBrainzID': id,
        },
      ],
    };

    test('sale de TheAudioDB y se baja una vez', () async {
      audioDb = (_) => sleeve(art: '$here/imagen.jpg');
      archive = (_) => 'imagen';
      expect(await sources.hasCover(costa), isTrue);
      final first = await sources.cover(costa);
      expect(first, isNotNull);
      expect(await sources.cover(costa), same(first));
      expect(paths(), ['/api/v1/json/123/searchalbum.php', '/imagen.jpg']);
      expect(asked.first.queryParameters, {'s': 'Ana Lago', 'a': 'Costa'});
    });

    test('si no está ahí, de Cover Art Archive', () async {
      archive = (_) => 'imagen';
      // Sabe cuál es en MusicBrainz, pero no tiene la imagen.
      audioDb = (_) => sleeve();
      expect(await sources.hasCover(costa), isTrue);
      expect(await sources.cover(costa), isNotNull);
      expect(paths().last, '/release-group/$_group/front-1200');

      // No lo conoce: se busca por su nombre.
      asked.clear();
      audioDb = (_) => 503;
      brainz = (_) => {
        'release-groups': [
          {'id': 'otro', 'title': 'Costa brava'},
          {'id': _group, 'title': 'Costa'},
        ],
      };
      final other = discKey('Ana Lago & Iris', 'Costa');
      expect(await sources.cover(other), isNotNull);
      expect(paths().last, '/release-group/$_group/front-1200');
      expect(
        asked.singleWhere((a) => a.path.startsWith('/ws/')).queryParameters,
        containsPair('query', 'releasegroup:"Costa" AND artist:"Ana Lago"'),
      );
    });

    test('no baja nada de otro sitio ni pide lo que no es un disco', () async {
      for (final url in [
        'https://ejemplo.com/a.jpg',
        'http://r2.theaudiodb.com/a.jpg',
        'https://faketheaudiodb.com/a.jpg',
        'file:///c:/a.jpg',
        'no es',
      ]) {
        audioDb = (_) => sleeve(art: url, id: '../../otra');
        final found = await AudioDb(server: here).find(costa);
        expect(found, (art: null, group: null), reason: url);
      }
      const own = 'https://r2.theaudiodb.com/images/a.jpg';
      audioDb = (_) => sleeve(art: own);
      final found = await AudioDb(server: here).find(costa);
      expect(found, (art: Uri.parse(own), group: _group));
    });

    test('un fallo no se recuerda, y si no hay no es un fallo', () async {
      audioDb = (_) => sleeve();
      archive = (_) => 500;
      await expectLater(sources.cover(costa), throwsA(isA<WebException>()));
      archive = (_) => 'imagen';
      expect(await sources.cover(costa), isNotNull);

      final none = discKey('Nadie', 'Nada');
      brainz = (_) => {'release-groups': <Object?>[]};
      audioDb = (_) => {'album': null};
      expect(await sources.hasCover(none), isFalse);
      expect(await sources.cover(none), isNull);
      // Los de varios artistas se llaman igual unos que otros.
      asked.clear();
      expect(
        await sources.hasCover(discKey('Varios Artistas', 'Éxitos')),
        isFalse,
      );
      expect(asked, isEmpty);
    });
  });
}
