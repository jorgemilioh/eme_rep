import '../src/rust/api/library.dart';

/// Cómo buscar una canción.
typedef Named = ({String title, String artist});

/// Lo que se añade al nombre y no es parte de él. Las versiones de verdad, como «en directo»,
/// se quedan.
const _extra =
    r'\b(official|oficial|video\s?clip|video|vídeo|audio|lyrics?|letra|visuali[sz]er|'
    r'remaster(ed|izad[oa])?|explicit|bonus|deluxe|expanded|edition|edición|'
    r'anniversary|aniversario|hd|hq|4k|\d{3,4}p|(cd|disco?)\s?\d+)\b';
const _guest = r'\b(feat|ft|featuring)\b';

final _notes = RegExp(
  '\\s*[(\\[][^)\\]]*$_extra[^)\\]]*[)\\]]',
  caseSensitive: false,
);
final _brackets = RegExp(
  '\\s*[(\\[][^)\\]]*($_extra|$_guest)[^)\\]]*[)\\]]',
  caseSensitive: false,
);
// Solo si no hay nada más: detrás del guion puede estar el título.
final _tail = RegExp(
  '\\s[-–|]\\s(\\s*($_extra|\\b(\\d{4}|music|versi[oó]n)\\b))+\\s*\$',
  caseSensitive: false,
);
final _guests = RegExp('\\s$_guest.*\$', caseSensitive: false);
final _numbered = RegExp(r'^\d{1,3}\s*[-._)]\s+');
final _channel = RegExp(r'(\s-\sTopic|VEVO)$', caseSensitive: false);
final _others = RegExp(
  r'\s*[;,/]\s+|\s+(&|x|vs\.?|y|and|con|with|feat\.?|ft\.?|featuring)\s+|;',
  caseSensitive: false,
);

/// [text] sin lo que le sobra; si no quedara nada, como estaba.
String cleaned(String text) {
  var out = text.contains(' ') ? text : text.replaceAll('_', ' ');
  for (final extra in [_numbered, _brackets, _tail, _guests]) {
    out = out.replaceAll(extra, '');
  }
  out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  return out.isEmpty ? text : out;
}

/// [text] sin lo que le añaden las tiendas, como «Remastered» o «Deluxe Edition».
String tidied(String text) {
  final out = text.replaceAll(_notes, '').replaceAll(_tail, '').trim();
  return out.isEmpty ? text : out;
}

/// El primero de varios artistas.
String mainArtist(String artist) {
  final own = artist.replaceFirst(_channel, '').trim();
  final first = own.split(_others).first.trim();
  return first.isEmpty ? own : first;
}

/// Los nombres con los que probar, del que tiene a otros más sencillos.
List<Named> namesOf(Track track) {
  final title = cleaned(track.title);
  final artist = mainArtist(track.artist);
  final all = [
    (title: track.title, artist: track.artist),
    (title: title, artist: artist),
    // «Artista - Título», como en muchos archivos descargados.
    if (title.split(RegExp(r'\s[-–]\s')) case [final by, ...final rest]
        when rest.isNotEmpty)
      (title: rest.join(' - ').trim(), artist: mainArtist(by)),
  ];
  final seen = <String>{};
  return [
    for (final n in all)
      if (n.title.isNotEmpty &&
          seen.add('${n.title}\n${n.artist}'.toLowerCase()))
        n,
  ];
}
