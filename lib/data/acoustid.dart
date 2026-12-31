import 'dart:convert';
import 'dart:io';

import '../app/web.dart';

/// https://acoustid.org: dice qué grabación es por su huella. Gratis para uso no comercial, con
/// una clave de la aplicación, que va dentro, y otra de cada usuario.
class AcoustId {
  AcoustId(
    String dataDir, {
    this.app = const String.fromEnvironment('ACOUSTID'),
    Uri? server,
  }) : _file = File('$dataDir/acoustid.json'),
       _server = server ?? Uri.parse('https://api.acoustid.org');

  /// Por debajo se parece, pero suele ser otra.
  static const _enough = .8;

  /// Las grabaciones de una huella suelen ser la misma, repetida.
  static const _most = 15;

  /// Aparte de los ajustes: Android los copia en la nube, y este archivo no.
  final File _file;
  final Uri _server;

  /// Admite tres por segundo.
  final _web = Web('AcoustID', gap: const Duration(milliseconds: 400));

  /// La clave de Eme Rep, de `claves.json`. Vacía si se compiló sin ella: entonces no se ofrece.
  final String app;

  /// La de quien usa la app.
  late String user = _read();

  bool get ready => app.isNotEmpty && user.isNotEmpty;

  String _read() {
    try {
      if (jsonDecode(_file.readAsStringSync()) case {
        'usuario': final String user,
      }) {
        return user;
      }
    } on Exception {
      // No hay, o no se entiende: como si no se hubiera puesto.
    }
    return '';
  }

  /// Vacía, se borra.
  Future<void> setUser(String key) async {
    if (key.isNotEmpty) {
      await _file.writeAsString(jsonEncode({'usuario': key}), flush: true);
    } else if (_file.existsSync()) {
      await _file.delete();
    }
    user = key;
  }

  /// Las grabaciones de MusicBrainz que suenan como [print].
  Future<List<String>> recordings(String print, {required int ms}) async {
    final Object? data;
    try {
      // En el cuerpo: en la dirección, las claves quedarían en los registros de cada servidor.
      data = await _web.json(
        _server.replace(path: '/v2/lookup'),
        form: {
          'format': 'json',
          'client': app,
          'user': user,
          'duration': '${(ms / 1000).round()}',
          'fingerprint': print,
          'meta': 'recordingids',
        },
      );
    } on WebException catch (e) {
      throw WebException(_reason(e.body) ?? e.message);
    }
    if (data case {'status': 'ok', 'results': final List<Object?> results}) {
      return {
        for (final r in results)
          if (r
              case {
                'score': final num score,
                'recordings': final List<Object?> all,
              }
              when score >= _enough)
            for (final one in all)
              if (one case {'id': final String id} when _isId(id)) id,
      }.take(_most).toList();
    }
    return const [];
  }

  static bool _isId(String text) =>
      RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(text);

  static String? _reason(List<int>? body) {
    try {
      final data = jsonDecode(utf8.decode(body ?? const []));
      return switch (data) {
        {'error': {'code': 4}} => 'AcoustID no acepta la clave de Eme Rep',
        {'error': {'code': 6 || 21}} => 'AcoustID no acepta tu clave personal',
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}
