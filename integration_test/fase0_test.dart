// Riesgos de la fase 0: Rust desde Dart, formatos, paso sin cortes y controles del sistema.
//   flutter test integration_test/fase0_test.dart -d windows --dart-define=AUDIO=<carpeta>
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../tool/escanear.dart';

import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/player/audio_engine.dart';
import 'package:reproductor/src/rust/api/library.dart';
import 'package:reproductor/src/rust/frb_generated.dart';

import '../tool/sin_hueco.dart';

const audio = String.fromEnvironment('AUDIO');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory data;
  late Library library;
  late MpvEngine engine;

  setUpAll(() async {
    await RustLib.init();
    data = await Directory.systemTemp.createTemp('reproductor');
    library = await Library.open(dataDir: data.path);
    engine = await MpvEngine.start();
  });

  tearDownAll(() async {
    await engine.dispose();
    library.dispose();
    try {
      await data.delete(recursive: true);
    } on FileSystemException {
      // Windows puede tardar en soltar la base de datos.
    }
  });

  Future<List<EngineItem>> items() async => [
    for (final t in await library.tracks(
      filter: allTracks,
      sort: Sort.title,
      offset: 0,
      limit: 100,
    ))
      EngineItem(key: t.id, path: t.path, title: t.title, artist: t.artist),
  ];

  /// Espera sonido de verdad: que la posición avance.
  Future<void> plays(EngineItem item) async {
    await engine.open(item);
    await engine.position
        .firstWhere((p) => p > const Duration(milliseconds: 700))
        .timeout(const Duration(seconds: 10));
  }

  test('Rust escanea, avisa del avance, lista y busca', () async {
    final events = await scanFolder(library, audio).toList();
    expect(events.last.summary?.added, 4);
    expect(events.last.summary?.unreadable, 0);
    expect(await library.count(filter: allTracks), 4);
    expect(await library.search(text: 'corte', limit: 10), hasLength(2));
    final again = await scanFolder(library, audio).last;
    expect(again.summary?.added, 0);
  });

  test('suenan FLAC, Opus y WAV', () async {
    final all = await items();
    for (final ext in ['.flac', '.opus', '.wav']) {
      await plays(all.firstWhere((i) => i.path.endsWith(ext)));
      // ignore: avoid_print
      print(
        '$ext suena por ${engine.player.state.settings.audioDriver} '
        '(${engine.duration.value})',
      );
    }
  });

  test('lo que se pide antes de arrancar espera, en su orden', () async {
    // Solo puede haber uno: ocupa el sitio del que ya estaba.
    await engine.dispose();
    final seen = Completer<void>();
    engine = MpvEngine(after: seen.future);
    final sounds = engine.position.firstWhere(
      (p) => p > const Duration(milliseconds: 300),
    );
    final asked = [
      engine.setVolume(.2),
      engine.open((await items()).first),
    ].wait;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(engine.playing.value, false);
    seen.complete();
    await asked;
    await sounds.timeout(const Duration(seconds: 10));
    expect(engine.player.state.settings.volume, closeTo(20, .1));
    await engine.setVolume(1);
  });

  test('un archivo que no existe avisa y no bloquea', () async {
    final error = engine.errors.first.timeout(const Duration(seconds: 10));
    await engine.open(
      const EngineItem(key: 999, path: r'C:\no\existe.flac', title: 'Nada'),
    );
    expect(await error, 999);
    await plays((await items()).first);
  });

  test('un audio falso no conecta a ningún sitio', () async {
    final asked = <Uri>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      asked.add(r.uri);
      r.response.close().ignore();
    });
    final to = 'http://127.0.0.1:${server.port}';
    final folder = await Directory('${data.path}/falsos').create();
    final fakes = {
      'm3u': '#EXTM3U\n#EXTINF:1,x\n$to/m3u\n',
      'red': '#EXTM3U\n\\\\127.0.0.1\\no-existe\\x.mp3\n',
      'edl en m3u': '#EXTM3U\nedl://$to/edl\n',
      'hls':
          '#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\n$to/hls.ts\n'
          '#EXT-X-ENDLIST\n',
      'pls': '[playlist]\nFile1=$to/pls\nNumberOfEntries=1\n',
      'edl': '# mpv EDL v0\n$to/edl\n',
      'concat': 'ffconcat version 1.0\nfile $to/concat\n',
    };
    for (final (i, MapEntry(key: name, value: text)) in fakes.entries.indexed) {
      final file = File('${folder.path}/$name.mp3');
      await file.writeAsString(text);
      final error = engine.errors.first.timeout(const Duration(seconds: 10));
      await engine.open(EngineItem(key: i, path: file.path, title: name));
      expect(await error, i, reason: name);
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(asked, isEmpty);
    await server.close(force: true);
    // Y lo de verdad sigue sonando.
    await plays((await items()).first);
  });

  test('pasa de canción sin hueco', () async {
    final cuts = (await items())
        .where((i) => i.title.contains('corte'))
        .toList();
    final joined = await measureJoin(
      engine,
      cuts.first,
      cuts.last,
      File('${data.path}/salida.wav'),
    );
    expect(isSeamless(joined), isTrue, reason: '$joined');
  });
}
