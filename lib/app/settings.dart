import 'package:flutter/foundation.dart';

import '../src/rust/api/library.dart';

/// Preferencias de la app, guardadas en la base de datos.
class Settings extends ChangeNotifier {
  Settings(this._library, this._values);

  static Future<Settings> load(Library library) async =>
      Settings(library, {...await library.settings()});

  final Library _library;
  final Map<String, String> _values;

  String? operator [](String key) => _values[key];

  Future<void> set(String key, String value) async {
    if (_values[key] == value) return;
    _values[key] = value;
    notifyListeners();
    await _library.setSetting(key: key, value: value);
  }
}
