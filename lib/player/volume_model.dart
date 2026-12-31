import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app/settings.dart';
import 'audio_engine.dart';

/// El volumen, de 0 a 1. En Android es el del móvil; en Windows, el de la app.
class VolumeModel extends ChangeNotifier {
  VolumeModel({
    required this.own,
    required this._read,
    required this._write,
    this._save,
  });

  factory VolumeModel.device(AudioEngine engine, Settings settings) {
    if (Platform.isAndroid) {
      const channel = MethodChannel('reproductor/volumen');
      return VolumeModel(
        own: false,
        read: () => channel.invokeMethod<double>('leer'),
        write: (level) => channel.invokeMethod<void>('poner', level),
      );
    }
    return VolumeModel.app(settings, engine.setVolume);
  }

  /// El de la app, que se recuerda.
  VolumeModel.app(Settings settings, Future<void> Function(double) write)
    : this(
        own: true,
        read: () async => double.tryParse(settings[_key] ?? '') ?? 1,
        write: write,
        save: (level) => settings.set(_key, level.toStringAsFixed(3)),
      );

  static const _key = 'volumen';

  /// Si lo lleva la app, que entonces enseña su control.
  final bool own;
  final Future<double?> Function() _read;
  final Future<void> Function(double) _write;
  final Future<void> Function(double)? _save;

  double get level => _level;
  double _level = 1;

  /// A dónde vuelve al quitar el silencio.
  double _loud = 1;

  /// Lo lee de nuevo: en el móvil también cambia con sus botones. `false` si no se puede cambiar.
  Future<bool> refresh() async {
    final level = await _read();
    if (level == null) return false;
    _show(level);
    return true;
  }

  /// Pone el volumen guardado al abrir la app.
  Future<void> restore() async {
    if (own && await refresh()) await _write(_level);
  }

  /// Con [keep] se recuerda para la próxima vez; mientras se arrastra no hace falta.
  Future<void> set(double level, {bool keep = true}) async {
    _show(level.clamp(0, 1));
    await _write(_level);
    if (keep) await _save?.call(_level);
  }

  Future<void> step(double by) => set(_level + by);

  /// El silencio no se recuerda, para no abrir otro día la app sin sonido.
  Future<void> toggleMute() =>
      _level > 0 ? set(0, keep: false) : set(_loud, keep: false);

  void _show(double level) {
    if (level > 0) _loud = level;
    if (level == _level) return;
    _level = level;
    notifyListeners();
  }
}
