import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:file_selector_windows/file_selector_windows.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _limit = 64 * 1024;

/// Un tema ocupa menos de 1 kB: de algo más grande no se lee más.
Future<String> readTheme(File file) async => utf8.decode(
  await file.openRead(0, _limit).expand((b) => b).toList(),
  allowMalformed: true,
);

const _channel = MethodChannel('reproductor/archivos');

/// Los archivos de una carpeta. Si no se puede usar, falla con [FileSystemException].
abstract interface class ThemeDisk {
  /// Crea la carpeta si falta, y dice si faltaba.
  Future<bool> create();
  Future<List<String>> names();

  /// Lo que hay en los que acaban en [ending]; vacío si uno no se puede leer.
  Future<Map<String, String>> read(String ending);
  Future<void> write(String name, String text);
  Future<void> delete(String name);
}

/// Por su ruta.
class _PathDisk implements ThemeDisk {
  const _PathDisk(this.path);

  final String path;

  File _file(String name) => File('$path${Platform.pathSeparator}$name');

  @override
  Future<bool> create() async {
    final folder = Directory(path);
    if (await folder.exists()) return false;
    await folder.create(recursive: true);
    return true;
  }

  @override
  Future<List<String>> names() async => [
    await for (final entry in Directory(path).list())
      if (entry is File) entry.uri.pathSegments.last,
  ];

  @override
  Future<Map<String, String>> read(String ending) async => {
    for (final name in await names())
      if (name.toLowerCase().endsWith(ending))
        // Otra app puede tenerlo abierto: se intentará la próxima vez.
        name: await readTheme(_file(name))
            .onError<FileSystemException>((_, _) => ''),
  };

  @override
  Future<void> write(String name, String text) =>
      _file(name).writeAsString(text, flush: true);

  @override
  Future<void> delete(String name) async {
    final file = _file(name);
    if (await file.exists()) await file.delete();
  }
}

/// En Android, la que ha elegido el usuario: la app no puede entrar en otra.
class _ChosenDisk implements ThemeDisk {
  const _ChosenDisk();

  static Future<T> _ask<T>(Future<T> asked) => asked.onError<PlatformException>(
    (e, _) => throw FileSystemException(e.message ?? 'No se pudo usar'),
  );

  @override
  Future<bool> create() async => false;

  @override
  Future<List<String>> names() async =>
      await _ask<List<String>?>(_channel.invokeListMethod('nombres')) ??
      const [];

  @override
  Future<Map<String, String>> read(String ending) async =>
      await _ask<Map<String, String>?>(
        _channel.invokeMapMethod('leer', ending),
      ) ??
      const {};

  @override
  Future<void> write(String name, String text) => _ask(
    _channel.invokeMethod<void>('escribir', {'nombre': name, 'texto': text}),
  );

  @override
  Future<void> delete(String name) =>
      _ask(_channel.invokeMethod<void>('borrar', name));
}

/// Lo que el sistema hace con los archivos de tema. Las pruebas ponen otro.
class ThemeFiles {
  /// Si hay una carpeta que usar. En Android, solo si el usuario ha elegido una.
  Future<bool> hasFolder() async =>
      !Platform.isAndroid ||
      await _channel.invokeMethod<String>('carpeta') != null;

  /// La que se usa sin elegir otra. En Android no hay: vacía.
  Future<String> defaultFolder() async => Platform.isAndroid
      ? ''
      : '${(await getApplicationDocumentsDirectory()).path}'
            r'\Reproductor\Temas';

  ThemeDisk disk(String folder) =>
      Platform.isAndroid ? const _ChosenDisk() : _PathDisk(folder);

  /// Si se puede seguir sin carpeta.
  bool get optional => Platform.isAndroid;

  /// Deja de usar la elegida, y devuelve el permiso para entrar en ella.
  Future<void> leaveFolder() => _channel.invokeMethod<void>('dejarCarpeta');

  /// `null` si se cancela.
  Future<String?> chooseFolder() => Platform.isAndroid
      ? _channel.invokeMethod<String>('elegirCarpeta')
      : FileSelectorWindows().getDirectoryPath(
          confirmButtonText: 'Usar esta carpeta',
        );

  /// Lo que hay dentro de los archivos elegidos.
  Future<List<String>> open(String folder) async {
    if (Platform.isAndroid) {
      return await _channel.invokeListMethod<String>('abrir') ?? const [];
    }
    final files = await FileSelectorWindows().openFiles(
      initialDirectory: await Directory(folder).exists() ? folder : null,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Temas', extensions: ['tema', 'json']),
      ],
    );
    return _read([for (final f in files) f.path]);
  }

  /// Los que llegan de fuera: tocados o compartidos en Android, soltados en la ventana en Windows.
  Future<void> listen(void Function(List<String> texts) onThemes) async {
    Future<void> give(Object? list) async {
      final found = [...(list as List? ?? const []).cast<String>()];
      if (found.isEmpty) return;
      onThemes(Platform.isAndroid ? found : await _read(found));
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'recibidos') await give(call.arguments);
    });
    // El que abrió la app llegó antes de poder escucharlo.
    await give(await _channel.invokeListMethod<String>('pendientes'));
  }

  static Future<List<String>> _read(List<String> paths) async => [
    for (final path in paths)
      // Lo que no se puede leer, como una carpeta, no es un tema.
      await readTheme(File(path)).onError((_, _) => ''),
  ];

  bool get shares => Platform.isAndroid;

  /// Abre el panel de compartir.
  Future<void> share(String file, String text) =>
      _channel.invokeMethod<void>('compartir', {'nombre': file, 'texto': text});

  /// Abre la carpeta en el explorador.
  Future<void> reveal(String folder) => Process.start('explorer.exe', [folder]);
}
