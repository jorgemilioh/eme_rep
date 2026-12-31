// Qué pasa al acabar una canción si la siguiente está dañada o no hay más.
// flutter test integration_test/finales_test.dart -d windows
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

/// Un WAV de silencio.
Uint8List _silence(int seconds) {
  const rate = 8000;
  final size = rate * 2 * seconds;
  final b = ByteData(44 + size);
  void text(int at, String s) {
    for (final (i, c) in s.codeUnits.indexed) {
      b.setUint8(at + i, c);
    }
  }

  text(0, 'RIFF');
  b.setUint32(4, 36 + size, Endian.little);
  text(8, 'WAVEfmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  text(36, 'data');
  b.setUint32(40, size, Endian.little);
  return b.buffer.asUint8List();
}

void main() {
  prepare();

  testWidgets('salta las dañadas y vuelve a sonar tras el final', (
    tester,
  ) async {
    final folder = await Directory.systemTemp.createTemp('finales');
    await File('${folder.path}/a.wav').writeAsBytes(_silence(4));
    await File('${folder.path}/b.wav').writeAsString('esto no es música');
    await File('${folder.path}/c.wav').writeAsBytes(_silence(4));
    final w = await Walk.start(tester);
    await w.model.addFolder(folder.path);
    final found = await w.library.tracks(
      filter: allTracks,
      sort: Sort.album,
      offset: 0,
      limit: 5,
    );
    Track song(String name) => found.firstWhere((t) => t.path.endsWith(name));
    final (a, b, c) = (song('a.wav'), song('b.wav'), song('c.wav'));

    await w.player.play([a, b, c], 0);
    await w.until(() => w.player.current!.id == c.id, 'saltar la dañada');
    await w.until(() => w.player.playing, 'que siga sonando');

    for (final queue in [
      [a, b],
      [a],
    ]) {
      await w.player.play(queue, 0);
      await w.until(() => w.player.playing, 'que suene');
      await w.until(() => !w.player.playing, 'el final de $queue');
      expect(w.player.current!.id, a.id);
      await w.player.toggle();
      await w.until(
        () => w.player.playing && w.player.position.value.inMilliseconds > 500,
        'volver a sonar tras ${queue.length}',
      );
    }

    await w.player.cycleRepeat();
    await w.player.play([a, b], 0);
    await w.until(
      () => w.player.position.value.inMilliseconds > 3000,
      'el final',
    );
    await w.until(
      () =>
          w.player.playing &&
          w.player.position.value.inMilliseconds > 300 &&
          w.player.position.value.inMilliseconds < 2000,
      'dar la vuelta a la cola',
    );
    expect(w.player.current!.id, a.id);
    await w.end();
    await folder.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
