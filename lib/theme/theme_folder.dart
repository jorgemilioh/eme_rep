import 'dart:convert';

import '../app/theme_files.dart';
import 'app_theme.dart';

/// Los temas propios, cada uno en su archivo.
class ThemeFolder {
  const ThemeFolder(this._disk);

  final ThemeDisk _disk;

  static const extension = '.tema';

  /// El archivo de un tema, sin lo que Windows o Android no admiten en un nombre.
  static String fileOf(AppTheme theme, [int copy = 1]) {
    var name = theme.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-')
        .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
    if (RegExp(
      r'^(con|prn|aux|nul|com\d|lpt\d)$',
      caseSensitive: false,
    ).hasMatch(name)) {
      name = '$name-';
    }
    if (name.isEmpty) name = 'Tema';
    return '$name${copy == 1 ? '' : ' $copy'}$extension';
  }

  static String textOf(AppTheme theme) =>
      const JsonEncoder.withIndent('  ').convert(theme.portable);

  /// Crea la carpeta si falta, y dice si faltaba.
  Future<bool> create() => _disk.create();

  /// Por nombre de archivo; `null` los que no se entienden.
  Future<Map<String, AppTheme?>> read() async {
    final found = await _disk.read(extension);
    return found.map((name, text) {
      final theme = AppTheme.parse(text)?.portable;
      final own = name.substring(0, name.length - extension.length);
      return MapEntry(
        name,
        theme != null && theme.name.isEmpty ? theme.copyWith(name: own) : theme,
      );
    });
  }

  /// En su archivo [over] o en uno nuevo: nunca pisa otro. Devuelve el nombre.
  Future<String> write(AppTheme theme, {String? over}) async {
    var name = over ?? fileOf(theme);
    if (over == null) {
      // Ni Windows ni Android distinguen mayúsculas.
      final taken = {for (final n in await _disk.names()) n.toLowerCase()};
      for (var n = 2; taken.contains(name.toLowerCase()); n++) {
        name = fileOf(theme, n);
      }
    }
    await _disk.write(name, textOf(theme));
    return name;
  }

  Future<void> delete(String name) => _disk.delete(name);
}
