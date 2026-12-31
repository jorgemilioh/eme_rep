import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/settings.dart';
import 'package:reproductor/player/volume_model.dart';

import 'fakes.dart';

void main() {
  test('el volumen se recuerda, y el silencio no', () async {
    final settings = Settings(FakeLibrary(), {});
    final heard = <double>[];
    final volume = VolumeModel.app(settings, (v) async => heard.add(v));
    await volume.restore();
    expect(heard, [1]);
    await volume.set(.4);
    await volume.toggleMute();
    expect(volume.level, 0);

    // Otro día se abre como estaba antes de silenciar.
    final later = VolumeModel.app(settings, (v) async => heard.add(v));
    await later.restore();
    expect(later.level, .4);

    await volume.toggleMute();
    expect(volume.level, .4);
    await volume.step(-1);
    expect(volume.level, 0);
    await volume.step(2);
    expect(volume.level, 1);
  });

  test('si el aparato no deja cambiarlo, no se toca', () async {
    final volume = VolumeModel(
      own: false,
      read: () async => null,
      write: (_) async => fail('no debía cambiarse'),
    );
    expect(await volume.refresh(), isFalse);
    await volume.restore();
  });
}
