import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app/settings.dart';
import '../app/theme_files.dart';
import '../player/skins/player_skin.dart';
import 'app_theme.dart';
import 'theme_folder.dart';
import 'tones.dart';

/// Uno propio y su archivo; sin él, aún no se ha podido escribir.
typedef _Own = ({AppTheme theme, String? file});

/// El tema puesto y los del usuario, que viven en una carpeta. Se guarda copia en la base de
/// datos: sin la carpeta, los temas siguen ahí.
class ThemeModel extends ChangeNotifier {
  ThemeModel(this._settings, this.files, {this._dark = false}) {
    _kept = auto
        ? slot(dark: _dark)
        : AppTheme.parse(_settings[_key] ?? '') ?? AppTheme.night;
    _put(_kept);
    lastName = _kept.name;
    try {
      for (final data in jsonDecode(_settings[_ownKey] ?? '[]') as List) {
        final theme = AppTheme.parse(jsonEncode(data));
        if (theme == null) continue;
        _own.add((theme: theme, file: (data as Map)['archivo'] as String?));
      }
    } on Object {
      _own.clear();
    }
  }

  static const _key = 'tema';
  static const _ownKey = 'temas';
  static const _folderKey = 'carpetaTemas';
  static const _autoKey = 'temaAuto';
  static const _dayKey = 'temaDia';
  static const _nightKey = 'temaNoche';
  static const _steps = 50;

  final Settings _settings;
  final ThemeFiles files;

  List<_Own> _own = [];
  List<AppTheme> get own => [for (final o in _own) o.theme];

  /// El último guardado: mientras se arrastra, el que se ve es otro.
  late AppTheme _kept;
  final List<AppTheme> _before = [];

  /// Nombre del que se partió, para proponerlo al guardar.
  late String lastName;

  /// Si la última vez se pudo usar la carpeta.
  bool folderWorks = true;

  /// El que se ha elegido. Puesto, lleva además los colores de la carátula.
  AppTheme get theme => _theme;
  late AppTheme _theme;

  /// El color de la carátula que suena.
  int? _cover;

  void _put(AppTheme theme) {
    _theme = theme;
    AppTheme.current = dressed(theme, _cover);
  }

  /// Suena otra canción. Solo repinta si el tema toma algún color de ella.
  void wear(int? cover) {
    if (cover == _cover) return;
    _cover = cover;
    if (_theme.dyed.isEmpty) return;
    _put(_theme);
    notifyListeners();
  }

  bool get canUndo => _before.isNotEmpty;
  bool get saved => AppTheme.included.contains(theme) || own.contains(theme);

  /// Si queda igual que uno conocido, es ese.
  AppTheme _named(AppTheme theme) => theme.name.isNotEmpty
      ? theme
      : [...AppTheme.included, ...own].firstWhere(
          (t) => t == theme.copyWith(name: t.name),
          orElse: () => theme,
        );

  /// Lo enseña sin guardarlo todavía.
  void show(AppTheme theme) {
    theme = _named(theme);
    if (theme == _theme) return;
    _put(theme);
    notifyListeners();
  }

  Future<void> use(AppTheme theme) async {
    theme = _named(theme);
    if (theme != _kept) {
      _before.add(_kept);
      if (_before.length > _steps) _before.removeAt(0);
    }
    await _keep(theme);
  }

  Future<void> undo() async {
    if (canUndo) await _keep(_before.removeLast());
  }

  Future<void> _keep(AppTheme theme) async {
    _kept = theme;
    if (theme.name.isNotEmpty) lastName = theme.name;
    _put(theme);
    notifyListeners();
    if (auto) await _settings.set(_slotKey(_dark), jsonEncode(theme));
    await _settings.set(_key, jsonEncode(theme));
  }

  /// Pone un tema entero: también su reproductor, si no hay uno fijado.
  Future<void> pick(AppTheme theme) async {
    await PlayerSkin.yieldTo(_settings);
    await use(theme);
  }

  // ── Día y noche ────────────────────────────────────────────────────

  /// Si el sistema está en modo oscuro.
  bool _dark;

  /// Si hay un tema para cada momento, según el sistema.
  bool get auto => _settings[_autoKey] == 'si';

  static String _slotKey(bool dark) => dark ? _nightKey : _dayKey;

  AppTheme slot({required bool dark}) =>
      AppTheme.parse(_settings[_slotKey(dark)] ?? '') ??
      (dark ? AppTheme.night : AppTheme.included[1]);

  Future<void> setAuto(bool on) async {
    if (on) {
      // El puesto se queda en el momento que le va; el otro, el que hubiera.
      final dark = !Tones.light;
      await _settings.set(_slotKey(dark), jsonEncode(_kept));
    }
    await _settings.set(_autoKey, on ? 'si' : '');
    on ? await _turn() : notifyListeners();
  }

  Future<void> setSlot(AppTheme theme, {required bool dark}) async {
    if (dark == _dark) return pick(theme);
    await _settings.set(_slotKey(dark), jsonEncode(theme));
    notifyListeners();
  }

  /// El sistema ha cambiado entre claro y oscuro.
  Future<void> follow({required bool dark}) async {
    if (dark == _dark) return;
    _dark = dark;
    if (auto) await _turn();
  }

  Future<void> _turn() async {
    // Deshacer pondría el de día de noche.
    _before.clear();
    await PlayerSkin.yieldTo(_settings);
    await _keep(slot(dark: _dark));
  }

  // ── Los propios y su carpeta ───────────────────────────────────────

  Future<void> _work = Future.value();

  /// De uno en uno: guardar mientras se lee la carpeta perdería temas.
  Future<T> _inOrder<T>(Future<T> Function() job) {
    final done = _work.then((_) => job());
    _work = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Vacía si no hay ninguna.
  Future<String> folder() async =>
      ownFolder ? _settings[_folderKey]! : await files.defaultFolder();

  Future<ThemeFolder> _folder() async =>
      ThemeFolder(files.disk(await folder()));

  /// Si el usuario ha elegido otra.
  bool get ownFolder => (_settings[_folderKey] ?? '').isNotEmpty;

  /// Pone la lista al día con la carpeta: lo añadido, cambiado o borrado desde fuera.
  Future<void> sync() => _inOrder(_sync);

  Future<void> _sync() async {
    try {
      folderWorks = await files.hasFolder();
      if (folderWorks) {
        await _match(await _folder());
      } else {
        // Viven solo en la app: ya no son los de ningún archivo.
        _own = [for (final o in _own) (theme: o.theme, file: null)];
      }
    } on FileSystemException catch (e) {
      // Una carpeta en un disco sin conectar, por ejemplo. Los temas siguen aquí.
      debugPrint('No se pudo leer la carpeta de temas: $e');
      folderWorks = false;
    }
    notifyListeners();
    await _saveOwn();
  }

  Future<void> _match(ThemeFolder folder) async {
    // Si ha desaparecido entera, se rehace: nadie borra todos sus temas así.
    if (await folder.create()) {
      _own = [for (final o in _own) (theme: o.theme, file: null)];
    }
    final found = await folder.read();
    final next = <_Own>[];
    for (final o in _own) {
      if (o.file case final file?) {
        if (!found.containsKey(file)) continue;
        next.add((theme: _here(found.remove(file), o.theme), file: file));
        continue;
      }
      // Puede que ya esté, de otra instalación o de haber usado antes esta carpeta.
      final plain = o.theme.portable;
      final same = found.keys.where((f) => found[f] == plain).firstOrNull;
      if (same != null) found.remove(same);
      next.add((theme: o.theme, file: same ?? await folder.write(o.theme)));
    }
    found.forEach((file, theme) {
      if (theme != null) next.add((theme: theme, file: file));
    });
    _own = next;
  }

  /// El de la carpeta, con la imagen de fondo que ya tenía aquí.
  static AppTheme _here(AppTheme? found, AppTheme known) => found == null
      ? known
      : found.copyWith(name: found.name, image: () => known.image);

  /// `false`, y no cambia nada, si no se puede escribir ahí. Los archivos de antes se quedan.
  Future<bool> moveTo(String? path) => _inOrder(() async {
    final before = _own;
    try {
      _own = [for (final o in _own) (theme: o.theme, file: null)];
      await _match(
        ThemeFolder(files.disk(path ?? await files.defaultFolder())),
      );
    } on FileSystemException {
      _own = before;
      return false;
    }
    folderWorks = true;
    await _settings.set(_folderKey, path ?? '');
    notifyListeners();
    await _saveOwn();
    return true;
  });

  /// Sin carpeta: los temas se quedan en la app, y los archivos donde están.
  Future<void> leave() => _inOrder(() async {
    await files.leaveFolder();
    await _settings.set(_folderKey, '');
    await _sync();
  });

  /// Guarda el puesto; si ya había uno propio con ese nombre, lo sustituye.
  Future<void> save(String name) async {
    final theme = this.theme.copyWith(name: name);
    await _store(theme);
    await use(theme);
  }

  Future<void> _store(AppTheme theme) => _inOrder(() async {
    final at = _own.indexWhere((o) => o.theme.name == theme.name);
    var file = at < 0 ? null : _own[at].file;
    try {
      if (await files.hasFolder()) {
        final folder = await _folder();
        await folder.create();
        file = await folder.write(theme, over: file);
      } else {
        file = null;
      }
    } on FileSystemException catch (e) {
      debugPrint('No se pudo escribir el tema: $e');
      file = null;
      folderWorks = false;
    }
    final own = [..._own];
    final entry = (theme: theme, file: file);
    at < 0 ? own.add(entry) : own[at] = entry;
    _own = own;
    notifyListeners();
    await _saveOwn();
  });

  /// Añade los que valgan y, si es uno solo, lo pone. Devuelve sus nombres.
  Future<List<String>> import(List<String> texts) async {
    final added = <AppTheme>[];
    for (final text in texts) {
      final theme = AppTheme.parse(text)?.portable;
      if (theme != null) added.add(await _add(theme));
    }
    if (added.length == 1) await pick(added.single);
    return [for (final t in added) t.name];
  }

  /// Nunca pisa otro: si el nombre está cogido, lo numera.
  Future<AppTheme> _add(AppTheme theme) async {
    final wanted = theme.name.isEmpty ? 'Importado' : theme.name;
    final known = [...AppTheme.included, ...own];
    var name = wanted;
    for (var n = 2; known.any((t) => t.name == name); n++) {
      final same = known.firstWhere((t) => t.name == name);
      if (same.portable.copyWith(name: theme.name) == theme) return same;
      name = '$wanted $n';
    }
    final named = theme.copyWith(name: name);
    await _store(named);
    return named;
  }

  /// Borra también su archivo. Si no se puede, falla y el tema se queda.
  Future<void> remove(AppTheme theme) => _inOrder(() async {
    final gone = _own.where((o) => o.theme == theme).toList();
    if (gone.any((o) => o.file != null)) {
      final folder = await _folder();
      for (final o in gone) {
        if (o.file case final file?) await folder.delete(file);
      }
    }
    _own = [
      for (final o in _own)
        if (o.theme != theme) o,
    ];
    notifyListeners();
    await _saveOwn();
  });

  Future<void> _saveOwn() => _settings.set(
    _ownKey,
    jsonEncode([
      for (final o in _own) {...o.theme.toJson(), 'archivo': o.file},
    ]),
  );
}
