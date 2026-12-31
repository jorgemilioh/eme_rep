// Los controles multimedia del sistema mandan en la cola. En Windows, lanzar a la vez:
//   powershell -File tool/teclas_windows.ps1
//   flutter test integration_test/teclas_test.dart -d windows --dart-define=MUSICA=<carpeta>
import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/src/rust/api/library.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('pausa, sigue y salta desde el sistema', (tester) async {
    final w = await Walk.start(tester);
    await w.model.addFolder(music);
    // La última de la cola: solo la app sabe que después va la primera.
    final all = await w.library.tracks(
      filter: allTracks,
      sort: Sort.album,
      offset: 0,
      limit: 5,
    );
    await w.player.cycleRepeat();
    await w.player.play(all, 4);
    Future<void> until(bool Function() ok, String what) async {
      final end = DateTime.now().add(const Duration(seconds: 50));
      while (!ok()) {
        if (DateTime.now().isAfter(end)) fail('sin respuesta: $what');
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await until(() => w.player.playing, 'que suene');
    await until(() => !w.player.playing, 'pausa');
    await until(() => w.player.playing, 'seguir');
    // La primera de la carpeta de prueba está dañada: se salta y suena la segunda.
    await until(
      () => w.player.current!.id == all[1].id && w.player.playing,
      'siguiente',
    );
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 100)));
}
