import 'dart:typed_data';

import '../app/song_names.dart';
import '../app/web.dart';
import 'edition.dart';
import 'song_data.dart';

/// Un disco en TheAudioDB: dónde está su portada y cuál es en MusicBrainz, si lo dice.
typedef Sleeve = ({Uri? art, String? group});

/// https://www.theaudiodb.com: carátulas subidas por sus usuarios.
///
/// La clave es la pública, para uso personal: publicar la app en una tienda exige pagar.
class AudioDb {
  AudioDb({Uri? server})
    : _server = server ?? Uri.parse('https://www.theaudiodb.com'),
      // Treinta consultas por minuto.
      _web = Web(
        'TheAudioDB',
        gap: const Duration(seconds: 2),
        burst: 10,
        tries: 2,
        timeout: const Duration(seconds: 10),
        lanes: 3,
      ),
      _images = Web(
        'TheAudioDB',
        gap: const Duration(milliseconds: 100),
        lanes: 4,
      );

  final Uri _server;
  final Web _web;
  final Web _images;

  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  /// El disco [group], de MusicBrainz o de `discKey`.
  Future<Sleeve> find(String group) async {
    final disc = discOf(group);
    // Los discos de varios artistas se llaman igual unos que otros.
    if (disc != null && isVarious(disc.artist)) return (art: null, group: null);
    final data = mapOf(
      await _web.json(
        _server.replace(
          path:
              '/api/v1/json/123/'
              '${disc == null ? 'album-mb.php' : 'searchalbum.php'}',
          queryParameters: disc == null
              ? {'i': group}
              : {'s': mainArtist(disc.artist), 'a': disc.title},
        ),
      ),
    );
    for (final r in listOf(data['album'])) {
      if (disc != null &&
          (bare(textOf(r['strAlbum'])) != bare(disc.title) ||
              !sameArtist(textOf(r['strArtist']), disc.artist))) {
        continue;
      }
      final id = textOf(r['strMusicBrainzID']);
      return (
        art: _safe(textOf(r['strAlbumThumb'])),
        group: _id.hasMatch(id) ? id : null,
      );
    }
    return (art: null, group: null);
  }

  /// Solo direcciones suyas: la imagen se baja de donde diga la respuesta.
  Uri? _safe(String url) {
    final to = Uri.tryParse(url);
    if (to == null) return null;
    final own =
        to.scheme == 'https' &&
        (to.host == 'theaudiodb.com' || to.host.endsWith('.theaudiodb.com'));
    final same =
        (to.scheme, to.host, to.port) ==
        (_server.scheme, _server.host, _server.port);
    return own || same ? to : null;
  }

  Future<Uint8List?> image(Uri url) async {
    final found = await _images.bytes(url, limit: 20 << 20);
    return found == null ? null : Uint8List.fromList(found);
  }
}
