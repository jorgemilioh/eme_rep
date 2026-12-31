import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/settings.dart';
import 'package:reproductor/lyrics/lrclib.dart';
import 'package:reproductor/lyrics/lyrics_model.dart';
import 'package:reproductor/player/player_model.dart';
import 'package:reproductor/src/rust/api/library.dart';

import 'fakes.dart';

Lyrics words(List<int> starts) => Lyrics(
  synced: true,
  online: false,
  own: false,
  lines: [for (final s in starts) Line(startMs: s, text: '$s', words: [])],
);

class FakeLrclib extends Lrclib {
  FoundLyrics? answer;
  final List<int> asked = [];

  @override
  Future<FoundLyrics?> exact(Track track) async {
    asked.add(track.id);
    return answer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeEngine engine;
  late FakeLibrary library;
  late PlayerModel player;
  late LyricsModel model;
  late FakeLrclib web;

  setUp(() {
    engine = FakeEngine();
    library = FakeLibrary();
    player = PlayerModel(engine, library, '');
    model = LyricsModel(
      library,
      player,
      Settings(library, {'letra': 'si'}),
      readFile: (_) async => null,
      online: web = FakeLrclib(),
      settled: const Duration(milliseconds: 20),
    );
  });
  tearDown(() {
    model.dispose();
    player.dispose();
  });
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('encuentra la línea, también con retraso', () async {
    library.words[1] = words([1000, 2000, 2000, 5000]);
    await player.play([track(1)]);
    await settle();
    int at(int ms) => model.lineAt(Duration(milliseconds: ms));
    expect(
      [at(0), at(999), at(1000), at(2000), at(4999), at(9000)],
      [-1, -1, 0, 2, 2, 3],
    );
    await model.setDelay(const Duration(milliseconds: 500));
    expect([at(1499), at(1500)], [-1, 0]);
    expect(library.delays, {1: 500});
  });

  test('una letra que llega tarde no pisa la de otra canción', () async {
    library.words[1] = words([1]);
    library.words[2] = words([2]);
    library.slow[1] = const Duration(milliseconds: 40);
    await player.play([track(1), track(2)]);
    await player.next();
    await settle();
    expect(model.lyrics, library.words[2]);
  });

  test('sin letra se ve la carátula, y vuelve con la siguiente', () async {
    library.words[2] = words([1]);
    await player.play([track(1), track(2)]);
    await settle();
    expect(model.showing, isFalse);
    await player.next();
    await settle();
    expect(model.showing, isTrue);
    await model.toggle();
    expect(model.showing, isFalse);
  });

  test('solo busca sola si se activa, y no repite', () async {
    final songs = [for (var i = 1; i < 5; i++) track(i, artist: 'A')];
    await player.play(songs);
    await settle();
    expect(web.asked, isEmpty);
    await model.setAuto(true);
    await settle();
    expect(web.asked, [1]);
    expect(library.fromWeb[1]!.$1, isNull);

    // Pasar deprisa no pregunta por cada una.
    web.answer = FoundLyrics.read({'syncedLyrics': '[00:01.00]a'});
    library.delays[3] = 700;
    await player.next();
    await player.next();
    await settle();
    expect(web.asked, [1, 3]);
    expect(model.lyrics?.online, isTrue);
    expect(model.delay, Duration.zero);

    // La que no estaba no se vuelve a pedir; la que se quita, tampoco.
    await model.removeOnline(songs[2]);
    library.words.clear();
    await player.jump(0);
    await settle();
    await player.jump(2);
    await settle();
    expect(web.asked, [1, 3]);
  });

  test('el reloj avanza entre avisos y no retrocede tras un salto', () async {
    await player.play([track(1)]);
    engine.positions.add(const Duration(seconds: 10));
    await settle();
    expect(player.now, greaterThan(const Duration(milliseconds: 10040)));
    engine.answers = false;
    await player.seek(const Duration(seconds: 50));
    // Un aviso de antes del salto.
    engine.positions.add(const Duration(milliseconds: 10100));
    expect(player.position.value, const Duration(seconds: 50));
    engine.positions.add(const Duration(milliseconds: 50100));
    expect(player.position.value, const Duration(milliseconds: 50100));
    await player.engine.pause();
    final stopped = player.now;
    await settle();
    expect(player.now, stopped);
  });
}
