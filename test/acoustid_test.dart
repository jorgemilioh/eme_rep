import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/browser.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/data/acoustid.dart';

const _one = '38035858-e990-4d2e-bd1d-4a1d0a8a4d6c';
const _two = '4e0d8649-1f89-44f8-9c34-7b8d2b1b7b11';

void main() {
  late HttpServer server;
  late AcoustId sound;
  late Directory dir;
  late (int, Object?) answer;
  final asked = <(HttpRequest, Map<String, String>)>[];

  setUp(() async {
    asked.clear();
    dir = await Directory.systemTemp.createTemp('acoustid');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final body = await r.fold(<int>[], (all, part) => all..addAll(part));
      asked.add((r, Uri.splitQueryString(utf8.decode(gzip.decode(body)))));
      r.response.statusCode = answer.$1;
      if (answer.$1 == 302) r.response.headers.set('location', '/otra');
      r.response.write(jsonEncode(answer.$2));
      unawaited(r.response.close());
    });
    sound = AcoustId(
      dir.path,
      app: 'apli',
      server: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    expect(sound.ready, isFalse);
    await sound.setUser('yo');
    expect(sound.ready, isTrue);
  });
  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('la clave personal se recuerda, y al vaciarla no queda nada', () async {
    AcoustId open({String app = 'apli'}) => AcoustId(dir.path, app: app);
    expect((open().user, open().ready), ('yo', true));
    // Compilada sin la clave de la aplicación, no se puede usar.
    expect(open(app: '').ready, isFalse);
    final file = File('${dir.path}/acoustid.json');
    expect(file.readAsStringSync(), isNot(contains('apli')));
    await open().setUser('');
    expect(open().ready, isFalse);
    expect(dir.listSync(), isEmpty);

    // Antes se guardaban las dos.
    file.writeAsStringSync('{"aplicacion": "otra", "usuario": "yo"}');
    expect((open().app, open().user), ('apli', 'yo'));
    file.writeAsStringSync('{"usuario": 3');
    expect(open().ready, isFalse);
  });

  test('envía la huella, la duración y las claves, y nada más', () async {
    answer = (
      200,
      {
        'status': 'ok',
        'results': [
          {
            'score': .97,
            'recordings': [
              {'id': _one},
              {'id': 'otra cosa) OR artist:x'},
            ],
          },
          {
            'score': 0.9,
            'recordings': [
              {'id': _one},
              {'id': _two},
              'basura',
            ],
          },
          {
            'score': 0.4,
            'recordings': [
              {'id': '00000000-e990-4d2e-bd1d-4a1d0a8a4d6c'},
            ],
          },
          {'score': 1},
        ],
      },
    );
    expect(await sound.recordings('AQAB-_', ms: 201400), [_one, _two]);
    final (request, form) = asked.single;
    expect((request.method, request.uri.toString()), ('POST', '/v2/lookup'));
    expect(form, {
      'format': 'json',
      'client': 'apli',
      'user': 'yo',
      'duration': '201',
      'fingerprint': 'AQAB-_',
      'meta': 'recordingids',
    });
  });

  test('explica si una clave no vale, sin enseñarla', () async {
    for (final (code, text) in [
      (4, 'AcoustID no acepta la clave de Eme Rep'),
      (6, 'AcoustID no acepta tu clave personal'),
      (21, 'AcoustID no acepta tu clave personal'),
      (99, 'AcoustID ha fallado (error 400)'),
    ]) {
      answer = (
        400,
        {
          'status': 'error',
          'error': {'code': code, 'message': 'x'},
        },
      );
      await expectLater(
        sound.recordings('AQ', ms: 1000),
        throwsA(isA<WebException>().having((e) => e.message, 'aviso', text)),
      );
    }
  });

  test('las claves no se mandan a otra dirección', () async {
    answer = (302, null);
    await expectLater(
      sound.recordings('AQ', ms: 1000),
      throwsA(isA<WebException>()),
    );
    expect(asked, hasLength(1));
  });

  test('el navegador solo abre direcciones fijas y cifradas', () {
    expect(
      Outside.search.uri('letra a&b=c #/../x https://otra.com').toString(),
      'https://duckduckgo.com/'
      '?q=letra+a%26b%3Dc+%23%2F..%2Fx+https%3A%2F%2Fotra.com',
    );
    for (final o in Outside.values) {
      expect(o.uri('x').scheme, 'https');
    }
    expect(
      Outside.home.uri().toString(),
      'https://github.com/jorgemilioh/eme_rep',
    );
  });
}
