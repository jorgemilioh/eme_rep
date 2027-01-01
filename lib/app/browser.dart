import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Lo único que la app abre en el navegador: direcciones fijas y cifradas.
enum Outside {
  /// Buscar unas palabras.
  search('duckduckgo.com', '/'),
  acoustIdKey('acoustid.org', '/api-key'),

  /// El código de la app, y dónde escribir a su autor.
  home('github.com', '/jorgemilioh/eme_rep');

  const Outside(this._host, this._path);

  final String _host;
  final String _path;

  Uri uri([String? words]) =>
      Uri.https(_host, _path, words == null ? null : {'q': words});

  /// `false` si no hay navegador.
  Future<bool> open([String? words]) async {
    try {
      return await launchUrl(uri(words), mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }
}
