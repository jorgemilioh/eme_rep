import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:file_selector_windows/file_selector_windows.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../src/rust/api/library.dart';

/// Si el archivo ya no está y, cuando se puede, cómo recuperarlo: `false` si no se quiso.
typedef Discarded = ({bool gone, Future<bool> Function()? back});

/// Lo que hace falta del sistema para guardar datos en los archivos de música.
class SongFiles {
  const SongFiles();

  /// Las del sistema en el que está.
  factory SongFiles.device() =>
      Platform.isAndroid ? const _AndroidSongs() : const SongFiles();

  /// Si se escribe encima del archivo, en lugar de cambiarlo de golpe por otro: entonces no se
  /// puede tocar mientras suena.
  bool get inPlace => false;

  /// Permiso para cambiar los archivos de [songs].
  Future<bool> ask(List<Track> songs) async => true;

  /// Pone en su archivo lo corregido o, con [restore], deja el de antes.
  Future<Outcome> put(Library library, int id, {required bool restore}) =>
      library.save(id: id, restore: restore);

  /// Si se puede borrar sin pasar por la papelera. Entonces es el sistema quien pide confirmarlo.
  bool get canErase => false;

  /// Lleva su archivo a la papelera o, si [canErase], lo borra [forever]. `null` si el usuario no
  /// quiere.
  Future<Discarded?> discard(
    Library library,
    Track song, {
    bool forever = false,
  }) async =>
      (gone: await library.discard(id: song.id, done: false), back: null);

  /// Una imagen elegida por el usuario, para la carátula.
  Future<Uint8List?> pickImage() => pick(_images, 40 * 1024 * 1024);

  /// Un archivo de letra elegido por el usuario.
  Future<Uint8List?> pickLyrics() => pick(_lyrics, 512 * 1024);

  static const _images = XTypeGroup(
    label: 'Imágenes',
    extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
    mimeTypes: ['image/*'],
  );

  /// Android no sabe de qué tipo es un `.lrc`: los enseña todos.
  static const _lyrics = XTypeGroup(
    label: 'Letras',
    extensions: ['lrc', 'txt'],
    mimeTypes: ['*/*'],
  );

  /// Un archivo de [kind] y no más de [most] bytes. `null` si se cancela.
  @protected
  Future<Uint8List?> pick(XTypeGroup kind, int most) async {
    final chosen = await FileSelectorWindows().openFile(
      acceptedTypeGroups: [kind],
    );
    if (chosen == null) return null;
    if (await chosen.length() > most) {
      throw PlatformException(
        code: 'elegir',
        message: 'El archivo es demasiado grande',
      );
    }
    return chosen.readAsBytes();
  }
}

/// En Android los archivos no son de la app: el sistema pregunta al usuario y solo deja escribir
/// encima de los que acepte.
class _AndroidSongs extends SongFiles {
  const _AndroidSongs();

  static const _channel = MethodChannel('reproductor/canciones');

  /// El sistema no admite más de 2000 por pregunta.
  static const _atOnce = 1000;

  @override
  bool get inPlace => true;

  @override
  Future<bool> ask(List<Track> songs) async {
    try {
      for (var i = 0; i < songs.length; i += _atOnce) {
        final some = [for (final t in songs.skip(i).take(_atOnce)) t.path];
        if (await _channel.invokeMethod<bool>('permiso', some) != true) {
          return false;
        }
      }
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<Outcome> put(Library library, int id, {required bool restore}) async {
    final ready = await library.stage(id: id, restore: restore);
    if (ready.outcome != Outcome.done) return ready.outcome;
    var placed = false;
    try {
      await _channel.invokeMethod<void>('poner', {
        'cancion': ready.song,
        'nuevo': ready.fresh,
        'copia': ready.kept,
      });
      placed = true;
    } on PlatformException {
      // Sigue como estaba.
    }
    await library.settle(id: id, placed: placed);
    return placed ? Outcome.done : Outcome.locked;
  }

  @override
  bool get canErase => true;

  @override
  Future<Discarded?> discard(
    Library library,
    Track song, {
    bool forever = false,
  }) async {
    try {
      final uri = await _channel.invokeMethod<String>(
        forever ? 'borrar' : 'tirar',
        song.path,
      );
      if (uri == null) return null;
      return (
        gone: await library.discard(id: song.id, done: true),
        back: forever
            ? null
            : () async =>
                  await _channel.invokeMethod<String>('recuperar', uri) != null,
      );
    } on PlatformException {
      return (gone: false, back: null);
    }
  }

  @override
  Future<Uint8List?> pick(XTypeGroup kind, int most) => _channel.invokeMethod(
    'elegir',
    {'tipo': kind.mimeTypes!.single, 'maximo': most},
  );
}
