import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/version.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/lyrics/lrclib.dart';

import 'fakes.dart';

const _byWord = '''
version: '1.0'
lines:
- text: Ay corazón
  start_ms: 1000
  end_ms: 2000
  words:
  - text: 'Ay '
    start_ms: 1000
  - text: corazón
    start_ms: 1500
- text: "Tras un silencio: sigue"
  start_ms: 61050
''';

void main() {
  late HttpServer server;
  late Lrclib lrclib;
  late void Function(HttpRequest) answer;
  final asked = <HttpRequest>[];

  setUp(() async {
    asked.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      asked.add(r);
      answer(r);
      unawaited(r.response.close());
    });
    lrclib = Lrclib(server: Uri.parse('http://127.0.0.1:${server.port}'));
  });
  tearDown(() => server.close(force: true));

  void json(HttpRequest r, Object? data) =>
      r.response.add(utf8.encode(jsonEncode(data)));

  test('la versión es la de pubspec.yaml', () {
    final text = File('pubspec.yaml').readAsStringSync();
    expect(text, contains('\nversion: $appVersion+'));
  });

  test('los tiempos por palabra pasan a LRC', () {
    expect(
      wordsToLrc(_byWord),
      '[00:01.000]<00:01.000>Ay <00:01.500>corazón\n'
      '[00:02.000]\n'
      '[01:01.050]Tras un silencio: sigue\n',
    );
    for (final bad in ['', 'lines: 3', '- a: [', 'lines:\n- text: a']) {
      expect(wordsToLrc(bad), isNull, reason: bad);
    }
  });

  test('una letra hecha para bloquear se queda en sus líneas', () async {
    // Nueve listas que repiten la anterior nueve veces: 400 bytes que ocuparían gigas.
    final bomb = StringBuffer('a0: &a0 [x,x,x,x,x,x,x,x,x]\n');
    for (var i = 1; i < 10; i++) {
      final again = List.filled(9, '*a${i - 1}').join(',');
      bomb.writeln('a$i: &a$i [$again]');
    }
    bomb.write('lines:\n  - start_ms: 0\n    text: *a9\n');
    // Las mismas palabras en cada línea.
    final words = [for (var i = 0; i < 3000; i++) '{text: abcde, start_ms: 1}']
        .join(',');
    final repeated =
        'w: &w [$words]\nlines:\n'
        '${'- {start_ms: 1, words: *w}\n' * 3000}';
    final deep = 'lines: ${'[' * 100000}${']' * 100000}';
    answer = (r) => json(r, [
      for (final bad in ['$bomb', repeated, deep])
        {
          'trackName': 'T1',
          'duration': 100,
          'hasWordSync': true,
          'syncedLyrics': '[00:01.00]x',
          'lyricsfile': bad,
        },
      {'trackName': 'T1', 'duration': 100, 'plainLyrics': 'a' * 300000},
    ]);
    final clock = Stopwatch()..start();
    final found = await lrclib.search('t', track(1));
    expect(clock.elapsed, lessThan(const Duration(seconds: 9)));
    expect([for (final f in found) f.text], List.filled(3, '[00:01.00]x'));
  });

  test('sigue las redirecciones, pero no a otro tipo de dirección', () async {
    answer = (r) {
      if (r.uri.path == '/bien') return json(r, <Object>[]);
      r.response
        ..statusCode = 302
        ..headers.set('location', '/bien');
    };
    expect(await lrclib.search('t', track(1)), isEmpty);
    expect(asked, hasLength(2));
    for (final (to, says) in [
      ('https://127.0.0.1:${server.port}/', 'no es segura'),
      ('/', 'demasiadas vueltas'),
    ]) {
      answer = (r) => r.response
        ..statusCode = 302
        ..headers.set('location', to);
      await expectLater(
        lrclib.search('t', track(1)),
        throwsA(
          isA<WebException>().having((e) => e.message, 'aviso', contains(says)),
        ),
      );
    }
  });

  test('pide solo lo necesario y prefiere la letra por palabras', () async {
    answer = (r) => json(r, {
      'trackName': 'T1',
      'duration': 100.4,
      'hasWordSync': true,
      'plainLyrics': 'x',
      'syncedLyrics': '[00:01.00]x',
      'lyricsfile': _byWord,
    });
    final found = await lrclib.exact(track(1, artist: 'Ñu & Co'));
    expect(found!.byWord, isTrue);
    expect(asked.single.uri.queryParameters, {
      'track_name': 'T1',
      'artist_name': 'Ñu & Co',
      'duration': '100',
    });
    expect(asked.single.headers.value('user-agent'), 'Reproductor/$appVersion');
    // Sin artista no hay nada fiable que pedir.
    expect(await lrclib.exact(track(1)), isNull);
    expect(asked, hasLength(1));
  });

  test('no encontrarla no es un fallo', () async {
    answer = (r) => r.response.statusCode = 404;
    expect(await lrclib.exact(track(1, artist: 'A')), isNull);
  });

  test('sin lo que le sobra al nombre, y con algo más de margen', () async {
    Map<String, Object?> one(String title, num s, {String by = 'Ana'}) => {
      'trackName': title,
      'artistName': by,
      'duration': s,
      'syncedLyrics': '[00:01.00]$title $s',
    };
    answer = (r) => r.uri.path.endsWith('get')
        ? r.response.statusCode = 404
        : json(r, [
            one('Sur', 96, by: 'Otra'),
            one('Sur del todo', 100),
            one('Sur', 120),
            one('Sur', 104),
          ]);
    final video = track(
      1,
      title: 'Ana - Sur (Official Video)',
      artist: 'Canal',
    );
    final found = await lrclib.exact(video);
    expect(found!.text, '[00:01.00]Sur 104');
    expect(
      [for (final a in asked) a.uri.queryParameters['track_name']],
      ['Ana - Sur (Official Video)', 'Ana - Sur', 'Sur', 'Sur'],
    );

    // Al buscar a mano: si con el artista no hay nada, con el título solo.
    asked.clear();
    answer = (r) =>
        json(r, r.uri.queryParameters['q'] == 'Sur' ? [one('Sur', 100)] : []);
    expect(Lrclib.wordsFor(video), 'Sur Ana');
    expect(await lrclib.search('Sur Ana', video), hasLength(1));
    // Lo que escribe el usuario se busca tal cual.
    expect(await lrclib.search('otra cosa', video), isEmpty);
    expect(asked, hasLength(3));
  });

  test('ordena por duración y después por tipo', () async {
    Map<String, Object?> one(String name, num s, {bool timed = true}) => {
      'trackName': name,
      'duration': s,
      'plainLyrics': 'x',
      if (timed) 'syncedLyrics': '[00:01.00]x',
    };
    answer = (r) => json(r, [
      one('lejos', 200),
      one('sin tiempos', 100, timed: false),
      one('buena', 101),
      {'trackName': 'vacía', 'duration': 100, 'instrumental': true},
      'basura',
    ]);
    final found = await lrclib.search('t', track(1));
    expect([for (final f in found) f.title], ['buena', 'sin tiempos', 'lejos']);
  });

  test('espera lo que pide el servidor y vuelve a intentarlo', () async {
    answer = (r) {
      if (asked.length > 1) return json(r, <Object>[]);
      r.response
        ..statusCode = 429
        ..headers.set('retry-after', '1');
    };
    final clock = Stopwatch()..start();
    expect(await lrclib.search('t', track(1)), isEmpty);
    expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(1000));
  });

  test('una espera larga o un fallo se cuentan', () async {
    Future<void> fails(String says) => expectLater(
      lrclib.search('t', track(1)),
      throwsA(isA<WebException>().having((e) => e.message, 'aviso', says)),
    );
    answer = (r) => r.response.write('<html>');
    await fails('LRCLIB ha respondido algo que no se entiende');
    answer = (r) => r.response.statusCode = 500;
    await fails('LRCLIB ha fallado (error 500)');
    answer = (r) => r.response
      ..statusCode = 429
      ..headers.set('retry-after', '100');
    await expectLater(
      lrclib.search('t', track(1)),
      throwsA(
        isA<WebException>().having(
          (e) => e.message,
          'aviso',
          startsWith('LRCLIB pide esperar'),
        ),
      ),
    );
    expect(asked, hasLength(3));
  });

  test('sin conexión lo dice', () async {
    await server.close(force: true);
    await expectLater(
      lrclib.search('t', track(1)),
      throwsA(isA<WebException>()),
    );
  });
}
