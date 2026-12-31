import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('reproductor/letras');

/// En Android, los archivos de letra se leen de una carpeta elegida; en Windows, por su ruta.
final bool lyricsNeedFolder = Platform.isAndroid;

/// La carpeta elegida, o `null`.
Future<String?> lyricsFolder() async =>
    lyricsNeedFolder ? await _channel.invokeMethod<String>('carpeta') : null;

/// Abre el selector del sistema. `null` si se cancela.
Future<String?> chooseLyricsFolder() => _channel.invokeMethod<String>('elegir');

/// Deja de usarla, y devuelve el permiso para entrar en ella.
Future<void> leaveLyricsFolder() => _channel.invokeMethod<void>('dejar');

/// El archivo de letra de una canción, si hace falta que lo lea el sistema.
Future<Uint8List?> readLyricsFile(String song) async => lyricsNeedFolder
    ? await _channel.invokeMethod<Uint8List>('leer', song)
    : null;

/// Que no se apague la pantalla mientras se lee.
Future<void> keepScreenOn(bool on) async {
  if (Platform.isAndroid) await _channel.invokeMethod<void>('pantalla', on);
}
