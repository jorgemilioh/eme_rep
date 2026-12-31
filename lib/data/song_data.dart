import 'dart:convert';

import '../app/song_names.dart';
import '../src/rust/api/library.dart';

/// Un dato de la canción que se puede completar.
enum Field {
  title('Título'),
  artist('Artista'),
  album('Álbum'),
  albumArtist('Artista del álbum'),
  trackNo('Pista'),
  discNo('Disco'),
  year('Año'),
  genre('Género'),
  cover('Carátula');

  const Field(this.label);

  final String label;

  /// Lo que tiene ahora la canción; vacío si le falta.
  String of(Track t) => switch (this) {
    title => t.title,
    artist => t.artist,
    album => t.album,
    albumArtist => t.albumArtist,
    trackNo => '${t.trackNo ?? ''}',
    discNo => '${t.discNo ?? ''}',
    year => '${t.year ?? ''}',
    genre => t.genre,
    cover => t.cover ?? '',
  };
}

/// Sin mayúsculas ni tildes.
String folded(String text) {
  const from = 'áàâäãåéèêëíìîïóòôöõøúùûüñçýÿ';
  const to = 'aaaaaaeeeeiiiioooooouuuuncyy';
  final out = StringBuffer();
  for (final c in text.toLowerCase().split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  return '$out';
}

/// Para comparar textos: como [folded], y sin signos ni añadidos entre paréntesis.
String bare(String text) {
  final all = folded(text);
  // Un título que es todo paréntesis se queda como está.
  final short = all
      .replaceAll(RegExp(r'[(\[][^)\]]*[)\]]'), ' ')
      .replaceAll(RegExp(r'\s(feat|ft)\.?\s.*'), ' ');
  return (short.trim().isEmpty ? all : short).replaceAll(
    RegExp(r'[^\p{L}\p{N}]', unicode: true),
    '',
  );
}

/// Si [title] es alguno de los nombres que puede tener [track].
bool named(Track track, String title) =>
    namesOf(track).any((n) => bare(n.title) == bare(title));

/// Las comillas y guiones de imprenta no cuentan como un cambio.
String _plain(String text) => text
    .replaceAll(RegExp('[‘’ʼ]'), "'")
    .replaceAll(RegExp('[“”]'), '"')
    .replaceAll(RegExp('[‐‑–—]'), '-')
    .trim();

/// Lo encontrado para un álbum o una canción suelta.
class Proposal {
  const Proposal({
    required this.values,
    required this.group,
    required this.sure,
    this.cover = false,
    this.heard = false,
  });

  static Proposal? parse(String source) {
    try {
      final data = jsonDecode(source) as Map<String, Object?>;
      return Proposal(
        group: data['grupo']! as String,
        sure: data['segura']! as bool,
        cover: data['caratula'] == true,
        heard: data['oida'] == true,
        values: {
          for (final MapEntry(:key, :value)
              in (data['canciones']! as Map<String, Object?>).entries)
            int.parse(key): {
              for (final e in (value! as Map<String, Object?>).entries)
                Field.values.byName(e.key): e.value! as String,
            },
        },
      );
    } on Object {
      return null;
    }
  }

  String toJson() => jsonEncode({
    'grupo': group,
    'segura': sure,
    'caratula': cover,
    'oida': heard,
    'canciones': {
      for (final MapEntry(:key, :value) in values.entries)
        '$key': {for (final e in value.entries) e.key.name: e.value},
    },
  });

  /// Por canción. No incluye la carátula, que se pide con [group].
  final Map<int, Map<Field, String>> values;

  /// El disco en MusicBrainz, sin distinguir ediciones.
  final String group;

  /// Todo coincide: se puede aplicar sin mirarla.
  final bool sure;

  /// Si el disco tiene carátula.
  final bool cover;

  /// Reconocida por el sonido, y no por el nombre.
  final bool heard;

  /// Cuando lo demás ya está aplicado.
  Proposal onlyCover() => Proposal(
    values: {for (final id in values.keys) id: const {}},
    group: group,
    sure: sure,
    cover: true,
    heard: heard,
  );

  Proposal withCover() => Proposal(
    values: values,
    group: group,
    sure: sure,
    cover: true,
    heard: heard,
  );
}

/// Lo mismo que cambia en una o varias canciones: rellenar huecos o sustituir lo que hay.
class Change {
  Change(this.field, {required this.replaces});

  final Field field;
  final bool replaces;
  final List<({Track track, String to})> items = [];

  /// El valor nuevo, si es igual en todas.
  String? get common =>
      items.every((i) => i.to == items.first.to) ? items.first.to : null;

  /// El de ahora, si es igual en todas.
  String? get before {
    final all = {for (final i in items) field.of(i.track)};
    return all.length == 1 ? all.single : null;
  }
}

/// Qué cambiaría en [tracks].
List<Change> changesFor(Proposal proposal, List<Track> tracks) {
  final out = <Change>[];
  for (final field in Field.values) {
    final fills = Change(field, replaces: false);
    final replaces = Change(field, replaces: true);
    for (final track in tracks) {
      final to = field == Field.cover
          ? (proposal.cover ? proposal.group : '')
          : proposal.values[track.id]?[field] ?? '';
      final now = field.of(track);
      if (to.isEmpty || _plain(to) == _plain(now)) continue;
      (now.isEmpty ? fills : replaces).items.add((track: track, to: to));
    }
    out.addAll([fills, replaces].where((c) => c.items.isNotEmpty));
  }
  return out;
}
