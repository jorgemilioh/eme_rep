import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/player/audio_engine.dart';
import 'package:reproductor/player/play_queue.dart';
import 'package:reproductor/player/player_model.dart';

import 'fakes.dart';

void main() {
  late FakeEngine engine;
  late FakeLibrary library;
  late PlayerModel player;

  PlayerModel create() => PlayerModel(engine, library, '/c');
  Future<void> settle() => pumpEventQueue(times: 50);
  void listen(int from, int to) {
    for (var s = from; s <= to; s++) {
      engine.positions.add(Duration(seconds: s));
    }
  }

  setUp(() {
    engine = FakeEngine();
    library = FakeLibrary();
    player = create();
  });
  tearDown(() => player.dispose());

  final four = [for (var i = 0; i < 4; i++) track(i)];

  test('el motor solo recibe la que suena y sus vecinas', () async {
    await player.play(four, 1);
    expect(engine.opened, ['T1']);
    expect((engine.before!.title, engine.after!.title), ('T0', 'T2'));
    engine.finish();
    await settle();
    expect(player.current!.id, 2);
    // Sin volver a abrirla: así no hay hueco.
    expect(engine.opened, ['T1']);
    expect((engine.before!.title, engine.after!.title), ('T1', 'T3'));
    engine.finish();
    await settle();
    expect(engine.after, null);
    engine.finish();
    await settle();
    expect((player.current!.id, player.playing), (3, false));
  });

  test('al ocultar canciones se van de la cola y sigue la que toca', () async {
    await player.play([...four, track(1), track(4)], 1);
    await player.drop({0, 1, 2});
    expect([for (final e in player.queue.entries) e.track.id], [3, 4]);
    expect((player.current!.id, player.playing), (3, true));
    // Lo que no está en la cola no la toca.
    await player.drop({7});
    expect(player.current!.id, 3);

    // En aleatorio tampoco vuelven al ordenarla.
    await player.play(four, 2);
    await player.toggleShuffle();
    await player.drop({0, 3});
    expect(player.current!.id, 2);
    await player.toggleShuffle();
    expect([for (final e in player.queue.entries) e.track.id], [1, 2]);
    expect(player.current!.id, 2);
  });

  test('cada lista recuerda lo último que se oyó en ella', () async {
    var changes = 0;
    player.faces.addListener(() => changes++);
    await player.play(four, 1, 'liked');
    // Ponerla no basta: tiene que sonar.
    expect(library.heard, isEmpty);
    listen(1, 3);
    await settle();
    expect(library.heard, {'liked': 1});
    engine.finish();
    await settle();
    listen(1, 2);
    await settle();
    expect(library.heard, {'liked': 2});
    expect(changes, 2);

    // Lo que no sale de una lista no toca ninguna.
    await player.play(four, 0);
    listen(1, 2);
    await settle();
    expect(library.heard, {'liked': 2});

    // Al volver a abrir la app sigue siendo la misma.
    await player.play(four, 3, '7');
    await player.flush();
    final later = create();
    await later.restore();
    await later.toggle();
    listen(1, 2);
    await settle();
    expect(library.heard['7'], 3);
    later.dispose();
  });

  test('la velocidad de mientras se pulsa y la que se queda', () async {
    await player.play(four, 0);
    listen(1, 10);
    await player.setSpeed(2);
    expect((engine.speed, player.keptSpeed.value), (2, 1));
    // Un aviso a doble velocidad no es un salto, y cuenta como escuchado.
    for (var s = 13; s <= 34; s += 3) {
      engine.positions.add(Duration(seconds: s));
    }
    expect(library.plays, [0]);
    await player.releaseSpeed();
    expect(engine.speed, 1);

    // Con el candado sigue al cambiar de canción, y al soltar otra pulsación vuelve a ella.
    await player.setSpeed(1.5, keep: true);
    await player.next();
    expect((engine.speed, player.speed.value), (1.5, 1.5));
    await player.setSpeed(3);
    await player.releaseSpeed();
    expect(engine.speed, 1.5);
    await player.setSpeed(1, keep: true);
    expect(engine.speed, 1);
    // Nunca más allá de los topes.
    await player.setSpeed(9);
    expect(engine.speed, PlayerModel.maxSpeed);
  });

  test('repetir una y repetir todas', () async {
    await player.play(four, 3);
    await player.cycleRepeat();
    expect(engine.after!.title, 'T0');
    await player.cycleRepeat();
    expect(player.queue.repeat, Repeat.one);
    final first = engine.now!.key;
    engine.finish();
    await settle();
    expect(engine.now!.title, 'T3');
    expect(engine.now!.key, isNot(first));
    expect(engine.after!.title, 'T3');
  });

  test('muchos saltos seguidos acaban en la última pedida', () async {
    engine.delay = const Duration(milliseconds: 5);
    final many = [for (var i = 0; i < 50; i++) track(i)];
    final started = player.play(many, 0);
    for (var i = 0; i < 20; i++) {
      await player.next();
    }
    await started;
    expect(engine.now!.title, 'T20');
    expect(engine.after!.title, 'T21');
    expect(engine.opened.length, lessThan(5));
  });

  test('en pausa, cambiar de canción no la pone a sonar', () async {
    await player.play(four, 1);
    await player.toggle();
    await player.next();
    expect((engine.now!.title, player.playing), ('T2', false));
    await player.previous();
    expect((engine.now!.title, player.playing), ('T1', false));
    engine.commands.add(SystemSkip.next);
    await settle();
    expect((engine.now!.title, player.playing), ('T2', false));
    // Tampoco si la siguiente está rota y hay que saltarla.
    await player.previous();
    engine.broken = {'T2'};
    await player.next();
    await settle();
    expect((engine.now!.title, player.playing), ('T3', false));
    // Elegir una sí la pone.
    await player.jump(0);
    expect((engine.now!.title, player.playing), ('T0', true));
    await player.next();
    expect((engine.now!.title, player.playing), ('T1', true));
  });

  test('los botones del sistema siguen la cola', () async {
    await player.play(four, 1);
    engine.commands.add(SystemSkip.next);
    await settle();
    expect(player.current!.id, 2);
    engine.commands.add(SystemSkip.previous);
    await settle();
    expect(player.current!.id, 1);
    // Pasados unos segundos, «anterior» vuelve al principio.
    listen(0, 5);
    engine.commands.add(SystemSkip.previous);
    await settle();
    expect(player.current!.id, 1);
    expect(player.position.value, Duration.zero);
  });

  test('salta las rotas y se para si lo están todas', () async {
    engine.broken = {'T1', 'T2'};
    final failed = <int>[];
    player.failed.listen((t) => failed.add(t.id));
    await player.play(four, 1);
    await settle();
    expect(player.current!.id, 3);
    expect(failed, [1, 2]);

    engine.broken = {'T0', 'T1', 'T2', 'T3'};
    await player.cycleRepeat();
    await player.play(four, 0);
    await settle();
    expect(player.playing, isFalse);
    expect(engine.opened.length, lessThan(10));
  });

  test('salta la siguiente si falla antes de llegar a sonar', () async {
    await player.play(four, 0);
    engine.fails.add(engine.after!.key);
    engine.playing.value = false;
    await settle();
    expect((player.current!.id, player.playing), (2, true));

    // Si no queda ninguna detrás, vuelve a la que sonó, lista y en pausa.
    await player.jump(2);
    listen(0, 5);
    engine.fails.add(engine.after!.key);
    await settle();
    expect((player.current!.id, player.playing), (2, false));
    expect((engine.opened.last, player.position.value), ('T2', Duration.zero));
  });

  test('cerrar mientras se prepara la siguiente no da error', () async {
    engine.delay = const Duration(milliseconds: 20);
    final closing = PlayerModel(engine, library, '');
    final started = closing.play(four, 0);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    closing.dispose();
    engine.closed = true;
    await started;
  });

  test('cuenta como escuchada una vez y no al adelantar', () async {
    await player.play(four, 0);
    listen(0, 20);
    await player.seek(const Duration(seconds: 90));
    listen(91, 95);
    expect(library.plays, isEmpty);
    listen(96, 99);
    expect(library.plays, isEmpty);
    await player.seek(Duration.zero);
    listen(1, 40);
    expect(library.plays, [0]);
  });

  test('oculta guarda por dónde va cada 30 segundos, no cada 5', () async {
    await player.play(four, 0);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    int at() => library.stored!.positionMs ~/ 1000;
    listen(1, 8);
    expect(at(), 6);
    player.hidden = true;
    listen(9, 36);
    expect(at(), 6);
    listen(37, 40);
    expect(at(), 37);
    // Al pausar o cerrar, siempre.
    await player.flush();
    expect(at(), 40);
  });

  test('quitar la que suena sigue con la siguiente', () async {
    await player.play(four, 1);
    await player.removeAt(1);
    expect(engine.now!.title, 'T2');
    expect(player.playing, isTrue);
    await player.removeAt(2);
    expect(engine.now!.title, 'T2');
    expect(engine.after, null);
    await player.removeAt(1);
    expect((engine.now!.title, player.playing), ('T0', false));
    await player.removeAt(0);
    expect((player.current, player.playing), (null, false));
  });

  test('recupera la sesión, en pausa y sin lo borrado', () async {
    await player.play(four, 2);
    await player.toggleShuffle();
    await player.cycleRepeat();
    listen(0, 42);
    await player.flush();
    final order = [for (final e in player.queue.entries) e.track.id];
    player.dispose();

    engine = FakeEngine();
    library.gone = {order[1]};
    player = create();
    await player.restore();
    expect(
      [for (final e in player.queue.entries) e.track.id],
      [order[0], order[2], order[3]],
    );
    expect((player.current!.id, player.playing), (2, false));
    expect(engine.start, const Duration(seconds: 42));
    expect(player.position.value, const Duration(seconds: 42));
    expect(player.queue.repeat, Repeat.all);
    await player.toggleShuffle();
    expect([
      for (final e in player.queue.entries) e.track.id,
    ], [0, 1, 2, 3]..remove(order[1]));
  });
}
