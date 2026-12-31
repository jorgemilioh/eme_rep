import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/data/acoustid.dart';
import 'package:reproductor/data/data_model.dart';
import 'package:reproductor/data/edition.dart';
import 'package:reproductor/data/musicbrainz.dart';
import 'package:reproductor/data/song_data.dart';
import 'package:reproductor/data/song_files.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/player/player_model.dart';
import 'package:reproductor/src/rust/api/library.dart';

import 'fakes.dart';

Track song(
  int id,
  String title, {
  String artist = 'Los Faroles',
  String album = '',
  int? no,
  int? year,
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
  year: year,
  durationMs: ms,
  liked: false,
);

const _disc = Edition(
  id: 'e',
  group: 'g',
  title: 'Luz de cocina',
  artist: 'Los Faroles',
  date: '1999-05-01',
  kind: EditionKind.album,
  official: true,
  count: 3,
  genre: 'Rock',
  songs: [
    (title: 'Corredor', artist: 'Los Faroles', ms: 201000, disc: 1, no: 1),
    (title: 'Café (demo)', artist: 'Los Faroles', ms: 180000, disc: 1, no: 2),
    (title: 'Radio', artist: 'Los Faroles', ms: null, disc: 1, no: 3),
  ],
);

class FakeMusicBrainz extends MusicBrainz {
  List<Edition> answer = const [_disc];
  Object? fails;
  int asked = 0;

  Future<List<Edition>> _find() async {
    asked++;
    if (fails case final f?) throw f;
    return answer;
  }

  @override
  Future<List<Edition>> forSong(Track track, {String? words}) => _find();
  bool noAlbums = false;
  @override
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words}) async =>
      noAlbums ? const [] : _find();
  final Map<String, Edition> bySound = {};
  @override
  Future<List<Edition>> forRecordings(Track track, List<String> ids) async => [
    for (final id in ids) ?bySound[id],
  ];
  @override
  Future<Edition> complete(Edition e) async => e;
  @override
  Future<bool> hasCover(String group) async => true;
  Completer<Uint8List?>? slowCover;
  @override
  Future<Uint8List?> cover(String group) =>
      slowCover?.future ?? Future.value(Uint8List(1));
}

class FakeAcoustId extends AcoustId {
  FakeAcoustId() : super('', app: 'apli');

  @override
  bool ready = false;
  Object? fails;
  int asked = 0;

  @override
  Future<List<String>> recordings(String print, {required int ms}) async {
    asked++;
    if (fails case final f?) throw f;
    return ['r-$print'];
  }
}

/// Un sistema de mentira: no hay archivos, solo lo que se le pide.
class FakeSongs extends SongFiles {
  @override
  bool inPlace = false;
  bool allows = true;
  final List<List<int>> asked = [];
  final List<(int, bool)> put_ = [];
  Map<int, Outcome> fails = {};

  Discarded? discards;
  final List<bool> erased = [];
  @override
  Future<Discarded?> discard(
    Library library,
    Track song, {
    bool forever = false,
  }) async {
    erased.add(forever);
    if (discards?.gone ?? false) {
      (library as DataLibrary).tracks_.remove(song.id);
    }
    return discards;
  }

  @override
  Future<bool> ask(List<Track> songs) async {
    asked.add([for (final t in songs) t.id]);
    return allows;
  }

  @override
  Future<Outcome> put(Library library, int id, {required bool restore}) async {
    if (fails[id] case final why?) return why;
    put_.add((id, restore));
    (library as DataLibrary).onDisk(id, restore: restore);
    return Outcome.done;
  }
}

class DataLibrary extends FakeLibrary {
  DataLibrary(this.tracks_);

  final Map<int, Track> tracks_;
  final List<Fix> fixes = [];
  final Map<int, String?> looked = {};

  @override
  Future<List<Track>> tracksById({required Int64List ids}) async => [
    for (final id in ids.inner) ?tracks_[id],
  ];

  /// Los que no están no se pueden analizar.
  Map<int, String> prints = const {};
  @override
  Future<String?> fingerprint({required int id}) async => prints[id];
  final Set<int> apart = {};
  final Set<int> kept = {};
  List<int> halfway = const [];

  void onDisk(int id, {required bool restore}) {
    apart.remove(id);
    restore ? kept.remove(id) : kept.add(id);
  }

  @override
  Future<Int64List> unsaved() async => Int64List.fromList([...apart]);
  @override
  Future<Int64List> saved() async => Int64List.fromList([...kept]);
  @override
  Future<Int64List> cutShort() async => Int64List.fromList(halfway);
  @override
  Future<void> undoFixes({required Int64List ids}) async =>
      ids.inner.forEach(apart.remove);
  @override
  Future<void> fixTracks({required List<Fix> fixes}) async {
    this.fixes.addAll(fixes);
    apart.addAll(fixes.map((f) => f.id));
  }

  @override
  Future<(String, int)?> storeCover({required List<int> bytes}) async =>
      ('nueva', 7);
  @override
  Future<List<Int64List>> groups({required Int64List ids}) async => [
    if (together) ids else for (final id in ids.inner) Int64List.fromList([id]),
  ];
  bool together = false;
  @override
  Future<void> saveLookup({
    required Int64List ids,
    required int atMs,
    String? found,
  }) async {
    for (final (i, id) in ids.inner.indexed) {
      looked[id] = i == 0 ? found : null;
    }
  }

  @override
  Future<List<String>> lookups() async => [...looked.values.nonNulls];
  @override
  void stopScan() {}
  @override
  Future<int> count({required Filter filter}) async => tracks_.length;
  @override
  Future<List<String>> roots() async => const [];
  @override
  Future<List<String>> hidden() async => const [];
}

void main() {
  test('compara sin fijarse en tildes, signos ni añadidos', () {
    expect(bare('Café (Remastered 2011) feat. Otro'), bare('CAFE!'));
    expect(bare('(Nada)'), 'nada');
    expect(bare('東京'), '東京');
  });

  test('reparte un álbum por título y, si no, por número y duración', () {
    final tracks = [
      song(1, 'corredor', album: 'Luz de cocina'),
      song(2, 'Cafe', album: 'Luz de cocina', no: 2, ms: 181000),
      song(3, 'pista 3', album: 'Luz de cocina', no: 3, ms: 90000),
    ];
    final p = propose(tracks, _disc);
    expect(p.values[1]![Field.trackNo], '1');
    expect(p.values[2]![Field.title], 'Café (demo)');
    // No se parece ni en el título ni en la duración.
    expect(p.values[3]!.containsKey(Field.title), isFalse);
    expect(p.values[3]![Field.year], '1999');
    expect(p.sure, isFalse);
    expect(propose(tracks.take(2).toList(), _disc).sure, isTrue);

    // De ida y vuelta por la base de datos.
    final back = Proposal.parse(p.withCover().toJson())!;
    expect(back.toJson(), p.withCover().toJson());
    expect(Proposal.parse('{"grupo": 3}'), isNull);
  });

  test('separa lo que falta de lo que ya hay', () {
    final tracks = [
      song(1, 'Corredor', album: 'Luz de cocina', year: 2005),
      song(2, 'Café (demo)', album: 'Luz de cocina'),
    ];
    final changes = changesFor(propose(tracks, _disc).withCover(), tracks);
    Set<Field> of({required bool replaces}) => {
      for (final c in changes)
        if (c.replaces == replaces) c.field,
    };
    expect(of(replaces: true), {Field.year});
    expect(of(replaces: false), {
      Field.albumArtist,
      Field.trackNo,
      Field.year,
      Field.genre,
      Field.cover,
    });
    // Un apóstrofo de imprenta no es un cambio.
    const curly = Proposal(
      values: {
        1: {Field.title: 'Rock ’n’ Roll'},
      },
      group: 'g',
      sure: true,
    );
    expect(changesFor(curly, [song(1, "Rock 'n' Roll")]), isEmpty);
  });

  group('el servicio', () {
    late HttpServer server;
    late MusicBrainz music;
    late Object? Function(Uri) answer;
    final asked = <Uri>[];

    setUp(() async {
      asked.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) {
        asked.add(r.uri);
        final data = answer(r.uri);
        if (data == null) r.response.statusCode = 404;
        if (data is int) r.response.statusCode = data;
        r.response.add(utf8.encode(jsonEncode(data)));
        unawaited(r.response.close());
      });
      final here = Uri.parse('http://127.0.0.1:${server.port}');
      music = MusicBrainz(server: here, covers: here);
    });
    tearDown(() => server.close(force: true));

    Map<String, Object?> release(String group, String title, String date) => {
      'id': 'r-$group-$date',
      'title': title,
      'status': 'Official',
      'date': date,
      'release-group': {
        'id': group,
        'primary-type': 'Album',
        if (group == 'vivo') 'secondary-types': ['Live'],
      },
      'track-count': 10,
      'media': [
        {
          'position': 2,
          'track-offset': 3,
          'track': [
            {'number': 'A4'},
          ],
        },
      ],
    };

    test('de una canción da un disco de cada, el de estudio primero', () async {
      answer = (_) => {
        'recordings': [
          {
            'title': 'Time',
            'length': 200500,
            'artist-credit': [
              {'name': 'Uno', 'joinphrase': ' & '},
              {'name': 'Dos'},
            ],
            'releases': [
              release('vivo', 'En vivo', '1970'),
              release('estudio', 'Disco', '1994'),
              release('estudio', 'Disco', '1973-03-01'),
              {...release('estudio', 'Disco', '1972'), 'status': 'Promotion'},
            ],
          },
          {'title': 3, 'releases': 'basura'},
        ],
      };
      final found = await music.forSong(song(1, 'Time', artist: 'Uno & "Dos'));
      expect(
        [for (final e in found) (e.group, e.year)],
        [('estudio', '1973'), ('vivo', '1970')],
      );
      expect(found.first.songs.single, (
        title: 'Time',
        artist: 'Uno & Dos',
        ms: 200500,
        disc: 2,
        no: 4,
      ));
      expect(
        asked.single.queryParameters['query'],
        '((recording:"Time" AND artist:"Uno &  Dos" '
        'AND dur:[195000 TO 205000]) OR '
        '(recording:"Time" AND artist:"Uno" AND dur:[185000 TO 215000])) '
        'AND status:official',
      );
    });

    test('antes el disco de quien la canta que uno de varios', () async {
      Map<String, Object?> by(String group, String name, String date) => {
        ...release(group, group, date),
        'artist-credit': [
          {'name': name},
        ],
      };
      answer = (_) => {
        'recordings': [
          {
            'title': 'Mareas',
            'length': 200000,
            'artist-credit': [
              {'name': 'Ana Lago'},
            ],
            'releases': [
              by('Lo mejor', 'Varios', '2001'),
              by('Costa', 'Ana Lago', '2002'),
            ],
          },
        ],
      };
      final found = await music.forSong(song(1, 'Mareas', artist: 'Ana Lago'));
      expect([for (final e in found) e.title], ['Costa', 'Lo mejor']);
    });

    test('si no aparece, prueba sin lo que le sobra al nombre', () async {
      Object? found(String title) => {
        'recordings': [
          {
            'title': title,
            'length': 210000,
            'artist-credit': [
              {'name': 'Los Faroles'},
            ],
            'releases': [release('g', 'Luz de cocina', '1999')],
          },
        ],
      };
      List<String> queries() => [
        for (final a in asked) a.queryParameters['query']!,
      ];
      answer = (_) => found('Corredor');
      final track = song(
        1,
        'Corredor (Video Oficial)',
        artist: 'Los Faroles, Ana',
      );
      final got = await music.forSong(track);
      expect(got.single.songs.single.title, 'Corredor');
      // Los dos nombres van en la misma consulta: cada una tarda varios segundos.
      expect(
        queries().single,
        '((recording:"Corredor (Video Oficial)" AND artist:"Los Faroles, Ana" '
        'AND dur:[195000 TO 205000]) OR (recording:"Corredor" '
        'AND artist:"Los Faroles" AND dur:[185000 TO 215000])) '
        'AND status:official',
      );
      // Encontrada, pero se mira antes de aplicarla: el título cambia.
      expect(propose([track], got.single).sure, isFalse);

      // Si lo que sale es otra canción, se busca sin exigir tanto.
      asked.clear();
      answer = (_) => found('Corredor de fondo');
      await music.forSong(track);
      expect(queries().last, 'Corredor Los Faroles');
      expect(queries(), hasLength(2));

      asked.clear();
      answer = (_) => {'releases': <Object?>[]};
      await music.forAlbum([
        song(1, 'A', album: 'Luz [Deluxe Edition]'),
        song(2, 'B', album: 'Luz [Deluxe Edition]'),
      ]);
      expect(queries(), [
        '((release:"Luz [Deluxe Edition]" AND artist:"Los Faroles") OR '
            '(release:"Luz" AND artist:"Los Faroles"))',
      ]);
    });

    test('completa un disco con el año original y su género', () async {
      answer = (_) => {
        'release-group': {
          'first-release-date': '1973-03-01',
          'genres': [
            {'name': 'ambient', 'count': 3},
            {'name': 'art rock', 'count': 17},
          ],
        },
        'media': [
          {
            'position': 1,
            'tracks': [
              {
                'title': 'Uno',
                'position': 1,
                'length': 1000,
                'artist-credit': [
                  {'name': 'A'},
                ],
              },
              {'title': 'Dos', 'position': 2, 'length': null},
            ],
          },
        ],
      };
      final e = await music.complete(
        const Edition(
          id: 'x',
          group: 'g',
          title: 'D',
          artist: 'A',
          date: '2011',
          kind: EditionKind.album,
          official: true,
          count: 2,
        ),
      );
      expect((e.year, e.genre, e.songs.length), ('1973', 'Art rock', 2));
      expect(e.songs.last.ms, isNull);
    });

    test('sin carátula no hay fallo', () async {
      answer = (_) => null;
      expect(await music.hasCover('g'), isFalse);
      expect(asked.single.path, '/release-group/g/front-1200');
      expect(await music.cover('g'), isNull);
    });

    test('la carátula se pide en otro tamaño si falta', () async {
      answer = (u) => u.path.endsWith('500') ? 'imagen' : null;
      expect(await music.cover('g'), isNotNull);
      expect([for (final a in asked) a.path.split('-').last], ['1200', '500']);
      asked.clear();
      answer = (_) => 500;
      await expectLater(music.cover('h'), throwsA(isA<WebException>()));
      expect(asked, hasLength(2));
    });

    test('espera su turno lo que se le diga, y no más', () async {
      answer = (_) => 'sí';
      final url = Uri.parse('http://127.0.0.1:${server.port}');
      Future<void> four(int patience) {
        final web = Web(
          'Prueba',
          gap: const Duration(milliseconds: 300),
          patience: Duration(milliseconds: patience),
          lanes: 4,
        );
        return Future.wait([for (var i = 0; i < 4; i++) web.json(url)]);
      }

      await four(1200);
      await expectLater(four(400), throwsA(isA<WebException>()));
    });

    test('tras un rato sin usarlo admite varias consultas seguidas', () async {
      answer = (_) => 'sí';
      final web = Web(
        'Prueba',
        gap: const Duration(seconds: 3),
        burst: 3,
        tries: 1,
        rest: const Duration(seconds: 30),
        refusals: const {403},
      );
      final url = Uri.parse('http://127.0.0.1:${server.port}');
      final clock = Stopwatch()..start();
      for (var i = 0; i < 3; i++) {
        await web.json(url);
      }
      expect(clock.elapsedMilliseconds, lessThan(1500));
      await web.json(url);
      expect(clock.elapsedMilliseconds, inInclusiveRange(2500, 4500));

      // Si se niega, no se le vuelve a preguntar en un rato.
      answer = (_) => 403;
      Future<void> refused() =>
          expectLater(web.json(url), throwsA(isA<WebException>()));
      await refused();
      expect(web.busy.value, isTrue);
      final before = asked.length;
      await refused();
      expect(asked.length, before);
    });

    test('varias consultas a la vez, pero espaciadas', () async {
      final starts = <int>[];
      final clock = Stopwatch()..start();
      final slow = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var open = 0;
      var most = 0;
      slow.listen((r) async {
        starts.add(clock.elapsedMilliseconds);
        most = max(most, ++open);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        open--;
        r.response.write('1');
        await r.response.close();
      });
      final web = Web(
        'Prueba',
        gap: const Duration(milliseconds: 50),
        lanes: 3,
      );
      final url = Uri.parse('http://127.0.0.1:${slow.port}');
      await Future.wait([for (var i = 0; i < 5; i++) web.json(url)]);
      expect(most, 3);
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i] - starts[i - 1], greaterThan(30));
      }
      await slow.close(force: true);
    });
  });

  group('la biblioteca', () {
    late DataLibrary library;
    late FakeMusicBrainz music;
    late DataModel data;
    late LibraryModel model;
    late PlayerModel player;
    late FakeSongs songs;
    late FakeAcoustId sound;

    setUp(() {
      library = DataLibrary({
        1: song(1, 'Corredor'),
        2: song(2, 'Radio', artist: 'Otro'),
        3: song(3, 'Nada que ver'),
      });
      music = FakeMusicBrainz();
      model = LibraryModel(library, '');
      player = PlayerModel(FakeEngine(), library, '');
      songs = FakeSongs();
      sound = FakeAcoustId();
      data = DataModel(model, player, music, songs, sound, rest: Duration.zero);
    });
    tearDown(() {
      data.dispose();
      player.dispose();
      model.dispose();
    });

    test('guarda lo que encuentra y solo aplica lo que falta', () async {
      await data.searchIn([1, 2, 3]);
      expect((data.done, data.total), (3, 3));
      // La tercera no se parece a nada: ni se pregunta.
      expect(data.missing.single.single.id, 3);
      expect([for (final p in data.pending) p.tracks.single.id], [1, 2]);
      expect([for (final p in data.pending) p.proposal.sure], [true, false]);
      expect(library.fixes, isEmpty);

      // Al volver a abrir sigue ahí, y elegirla otra vez no la repite.
      await data.load();
      expect(data.pending, hasLength(2));
      await data.searchIn([1]);
      expect([for (final p in data.pending) p.tracks.single.id], [1, 2]);

      await player.play([library.tracks_[1]!]);
      library.tracks_[1] = song(1, 'Corredor', album: 'Luz de cocina');
      await data.applySure();
      final [fix, art] = library.fixes;
      expect((fix.id, fix.title, fix.artist), (1, null, null));
      expect((fix.album, fix.year), ('Luz de cocina', 1999));
      expect((art.id, art.album, art.cover), (1, null, 'nueva'));
      expect(data.pending.single.tracks.single.id, 2);
      expect(data.saved, {1});
      expect(data.unsaved, isEmpty);
      expect(songs.asked.single, [1]);
      expect(songs.put_, [(1, false)]);
      expect(player.current!.album, 'Luz de cocina');

      await data.discard(data.pending.single);
      expect(data.pending, isEmpty);
    });

    test('la carátula que tarda se pone sola al llegar', () async {
      await data.searchIn([1]);
      final one = data.pending.single;
      Future<void> soon() =>
          Future<void>.delayed(const Duration(milliseconds: 20));
      final news = <String>[];
      data.news.listen(news.add);

      music.slowCover = Completer();
      final said = await data.apply(one.proposal, one.fills);
      expect(said, contains('se pondrá sola'));
      // Lo demás ya se ve; el archivo espera, para escribirlo una sola vez.
      expect(library.fixes.single.album, 'Luz de cocina');
      expect(songs.put_, isEmpty);
      expect(data.pending, isEmpty);
      music.slowCover!.complete(Uint8List(1));
      await soon();
      expect(library.fixes.last.cover, 'nueva');
      expect(songs.put_, [(1, false)]);
      expect(news, isEmpty);
      expect(data.pending, isEmpty);

      // Si no llega, se dice y sigue pendiente.
      music.slowCover = Completer();
      await data.apply(one.proposal, one.fills);
      music.slowCover!.completeError(const WebException('No responde'));
      await soon();
      expect(news.single, startsWith('Sin carátula: No responde.'));
      expect(data.pending.single.fills.single.field, Field.cover);
      expect(songs.put_, hasLength(2));

      // Si se vuelve atrás antes de que llegue, no se pone.
      music.slowCover = Completer();
      library.fixes.clear();
      await data.apply(one.proposal, one.fills);
      await data.undo([1]);
      songs.put_.clear();
      music.slowCover!.complete(Uint8List(1));
      await soon();
      expect(library.fixes.where((f) => f.cover != null), isEmpty);
      expect(songs.put_, isEmpty);
      expect(data.pending, isEmpty);
    });

    test('al eliminar una canción se va también de la cola', () async {
      final all = [...library.tracks_.values];
      await player.play(all, 1);
      songs.discards = null;
      expect(await data.remove(all[1]), isNull);
      songs.discards = (gone: false, back: null);
      expect((await data.remove(all[1]))!.gone, isFalse);
      expect(player.queue.length, 3);

      songs.discards = (gone: true, back: null);
      await data.remove(all[1]);
      expect(player.current!.id, 3);
      expect(player.playing, isTrue);
      // Era la última: se queda en la anterior, parada.
      await data.remove(all[2], forever: true);
      expect((player.current!.id, player.playing), (1, false));
      await data.remove(all[0]);
      expect(player.current, isNull);
      expect(songs.erased, [false, false, false, true, false]);
    });

    test('lo que no llega a su archivo se queda en la app', () async {
      final all = [...library.tracks_.values];
      songs.fails = {1: Outcome.format, 2: Outcome.format, 3: Outcome.locked};
      final said = await data.edit(all, {Field.genre: 'Rock', Field.year: ''});
      expect(said, contains('2 canciones quedan solo en la app: su formato'));
      expect(said, contains('1 canción queda solo en la app: el archivo está'));
      expect(library.fixes.first.year, 0);
      expect(
        (library.fixes.first.genre, library.fixes.first.title),
        ('Rock', null),
      );
      expect(data.unsaved, {1, 2, 3});

      songs.allows = false;
      await data.saveAll();
      expect(data.says, startsWith('Sin permiso'));
      expect(songs.put_, isEmpty);

      songs
        ..allows = true
        ..fails = {3: Outcome.locked};
      await data.saveAll();
      expect(data.saved, {1, 2});
      expect(data.unsaved, {3});
      expect(data.working, isNull);

      // Volver atrás no pide permiso para la que nunca se tocó.
      songs.asked.clear();
      expect(await data.undo(data.fixed), isNull);
      expect(songs.asked.single, [1, 2]);
      expect(data.fixed, isEmpty);
    });

    test('en Android, la que suena espera a que cambie', () async {
      songs.inPlace = true;
      final all = [...library.tracks_.values];
      await player.play(all, 0);
      final said = await data.edit(all, {Field.genre: 'Rock'});
      expect(said, contains('al cambiar de canción'));
      // La siguiente también está abierta.
      expect(songs.put_, [(3, false)]);
      expect(data.unsaved, {1, 2});
      await player.jump(2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(songs.put_, [(3, false), (1, false)]);
      expect(songs.asked, hasLength(1));
      await player.play([all[2]]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(data.unsaved, isEmpty);
    });

    test('lo que se cortó a la mitad se termina', () async {
      library
        ..halfway = [1, 2]
        ..apart.add(1)
        ..kept.add(2);
      await data.load();
      expect(data.cut, {1, 2});
      await data.saveAll();
      // La segunda se cortó al volver atrás.
      expect(songs.put_, [(2, true), (1, false)]);
      expect(data.saved, {1});
      expect({...data.cut, ...data.unsaved}, isEmpty);
    });

    test('lo que no aparece por el nombre se reconoce por el sonido', () async {
      library.prints = {3: 'x'};
      music.bySound['r-x'] = const Edition(
        id: 'h',
        group: 'h',
        title: 'Otro disco',
        artist: 'Ana Lago',
        date: '2001',
        kind: EditionKind.album,
        official: true,
        count: 9,
        heard: true,
        songs: [
          (title: 'Mareas', artist: 'Ana Lago', ms: 200000, disc: 1, no: 4),
        ],
      );
      // Sin claves no se analiza nada.
      await data.searchIn([3]);
      expect(sound.asked, 0);
      expect(data.missing, hasLength(1));

      sound.ready = true;
      await data.searchIn([1, 3]);
      expect(sound.asked, 1);
      expect(data.missing, isEmpty);
      final one = data.pending.last;
      expect((one.tracks.single.id, one.proposal.heard), (3, true));
      // Cambia el nombre: hay que mirarlo antes, y se recuerda al volver.
      expect(one.proposal.sure, isFalse);
      expect(Proposal.parse(one.proposal.toJson())!.heard, isTrue);

      // Con una clave mala se sigue sin él, y se dice una vez al final.
      sound.fails = const WebException('AcoustID no acepta tu clave personal');
      await data.searchIn([3, 1]);
      expect(sound.asked, 2);
      expect((data.done, data.total), (2, 2));
      expect(data.says, 'AcoustID no acepta tu clave personal.');
    });

    test('un álbum que no aparece se busca canción a canción', () async {
      library.together = true;
      music.noAlbums = true;
      await data.searchIn([1, 2, 3]);
      expect((data.done, data.total), (1, 1));
      expect([for (final p in data.pending) p.tracks.single.id], [1, 2]);
      expect(data.missing.single.single.id, 3);
      expect(data.says, isNull);
      // Si no aparece ninguna, se dice del álbum entero.
      music.answer = const [];
      await data.searchIn([1, 2, 3]);
      expect(data.missing.single, hasLength(3));
    });

    test('se puede parar, seguir y añadir más', () async {
      void stop() {
        if (data.searching && data.done == 1 && !data.stopping) data.stop();
      }

      data.addListener(stop);
      await data.searchIn([1, 2, 3, 1, 2]);
      // Las que ya se habían pedido se terminan.
      expect((data.done, data.left), (3, 2));
      data.removeListener(stop);
      await data.resume();
      expect((data.done, data.total, data.left), (5, 5, 0));
      final going = data.searchIn([1]);
      await data.searchIn([2, 3]);
      await going;
      expect((data.done, data.total), (3, 3));
    });

    test('si el servicio falla, insiste y lo deja para luego', () async {
      music.fails = const WebException('Está ocupado');
      await data.searchIn([1, 2, 3]);
      expect(music.asked, inInclusiveRange(6, 18));
      expect(data.says, startsWith('Está ocupado'));
      expect(data.left, 3);
      expect((data.done, library.looked.length), (0, 0));
      music.fails = null;
      await data.resume();
      expect((data.done, data.says), (3, null));
    });
  });
}
