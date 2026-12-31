import 'dart:io';
import 'dart:typed_data';

import 'package:reproductor/player/audio_engine.dart';

/// Muestras y mayor salto entre dos seguidas al reproducir dos canciones de un tirón.
typedef Joined = ({int frames, int jump});

/// Graba en `out` lo que sonaría, en lugar de mandarlo al altavoz, y lo mide.
Future<Joined> measureJoin(
  MpvEngine engine,
  EngineItem first,
  EngineItem second,
  File out,
) async {
  // ignore: invalid_use_of_visible_for_testing_member
  final player = engine.player;
  await player.stop();
  await player.setRawProperty('ao-pcm-file', out.path);
  await player.setRawProperty('ao', 'pcm');
  final done = player.stream.completed.firstWhere((c) => c);
  // En pausa, para que la siguiente esté puesta antes de que acabe la primera.
  await engine.open(first, play: false);
  await engine.setNeighbors(null, second);
  await engine.play();
  await done.timeout(const Duration(seconds: 30));
  await player.stop();
  await player.setRawProperty('ao', '');

  final wav = ByteData.sublistView(await out.readAsBytes());
  var start = 12;
  while (wav.getUint32(start) != 0x64617461 /* data */ ) {
    start += 8 + wav.getUint32(start + 4, Endian.little);
  }
  start += 8;
  if (wav.getUint16(22, Endian.little) != 2 ||
      wav.getUint16(34, Endian.little) != 16) {
    throw const FormatException('se esperaba estéreo de 16 bits');
  }
  final frames = (wav.lengthInBytes - start) ~/ 4;
  int at(int i) => wav.getInt16(start + i * 4, Endian.little);
  var jump = 0;
  for (var i = 1; i < frames; i++) {
    final step = (at(i) - at(i - 1)).abs();
    if (step > jump) jump = step;
  }
  return (frames: frames, jump: jump);
}

/// Los dos cortes suman 8 s exactos a 48 kHz, y su tono de 440 Hz cambia como mucho 472 por muestra.
bool isSeamless(Joined j) => j.frames == 48000 * 8 && j.jump < 480;
