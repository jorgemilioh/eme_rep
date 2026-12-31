import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('reproductor/musica');

/// Pide permiso para leer la música. En Windows no hace falta.
Future<bool> requestMusicAccess() async =>
    !Platform.isAndroid ||
    (await _channel.invokeMethod<bool>('permiso') ?? false);

/// La música que conoce el sistema, o `null` donde se eligen carpetas.
Future<List<String>?> systemMusic() async => Platform.isAndroid
    ? await _channel.invokeListMethod<String>('canciones')
    : null;
