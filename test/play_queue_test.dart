import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/player/play_queue.dart';

import 'fakes.dart';

void main() {
  late PlayQueue q;
  List<int> ids() => [for (final e in q.entries) e.track.id];

  setUp(() => q = PlayQueue()..set([for (var i = 0; i < 6; i++) track(i)], 2));

  test('siguiente y anterior según el modo de repetir', () {
    q.at = 5;
    expect(q.after(ended: true), null);
    expect(q.before(), 4);
    q.repeat = Repeat.all;
    expect(q.after(ended: true), 0);
    q.repeat = Repeat.one;
    expect(q.after(ended: true), 5);
    // El botón de siguiente sí sale de la canción repetida.
    expect(q.after(ended: false), 0);
    q.at = 0;
    expect(q.before(), 5);
    q.repeat = Repeat.off;
    expect(q.before(), null);
  });

  test('mezclar y volver conserva lo que suena y no pierde ninguna', () {
    q.shuffle(Random(2));
    expect(q.current!.track.id, 2);
    expect(q.at, 0);
    expect(ids().toSet(), {0, 1, 2, 3, 4, 5});
    expect(ids(), isNot([2, 0, 1, 3, 4, 5]));
    q.at = 3;
    final sounding = q.current!.track.id;
    q.unshuffle();
    expect(ids(), [0, 1, 2, 3, 4, 5]);
    expect(q.current!.track.id, sounding);
  });

  test('una cola nueva sigue en aleatorio', () {
    q.shuffle();
    q.set([track(7), track(8), track(9)], 1);
    expect(q.shuffled, isTrue);
    expect(q.current!.track.id, 8);
    q.unshuffle();
    expect(ids(), [7, 8, 9]);
    expect(q.at, 1);
  });

  test('añadir detrás de la actual también cuenta al deshacer la mezcla', () {
    q.shuffle(Random(2));
    q
      ..playNext([track(10), track(11)])
      ..add([track(12)]);
    expect(ids().take(3), [2, 10, 11]);
    expect(ids().last, 12);
    q.unshuffle();
    expect(ids(), [0, 1, 2, 10, 11, 3, 4, 5, 12]);
  });

  test('quitar y mover no cambian lo que suena', () {
    q.removeAt(0);
    expect(q.current!.track.id, 2);
    q.removeAt(3);
    expect(ids(), [1, 2, 3, 5]);
    q.move(3, 0);
    expect(ids(), [5, 1, 2, 3]);
    expect(q.current!.track.id, 2);
    q.move(2, 3);
    expect(q.at, 3);
  });

  test('quitar la que suena deja la siguiente', () {
    q.removeAt(2);
    expect(q.current!.track.id, 3);
    q.at = q.length - 1;
    q.removeAt(q.at);
    expect(q.current!.track.id, 4);
  });

  test('distingue la misma canción repetida', () {
    q.set([track(1), track(1), track(1)], 1);
    expect(q.indexOf(q.current!), 1);
    q.shuffle();
    q.unshuffle();
    expect(q.at, 1);
  });
}
