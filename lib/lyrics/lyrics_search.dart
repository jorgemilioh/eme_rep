import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/web_search.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import 'lrclib.dart';

/// Busca en Internet y deja elegir entre las letras que se parecen.
Future<void> showLyricsSearch(BuildContext context, Track track) async {
  final model = Scope.of(context).lyrics;
  final chosen = await showWebSearch<FoundLyrics>(
    context,
    title: 'Buscar letra',
    detail: joined([track.title, length(track.durationMs)]),
    words: Lrclib.wordsFor(track),
    search: (words) => model.search(words, track),
    row: (f) => (
      title: f.title,
      details: [
        joined([f.artist, f.album]),
        joined([
          f.byWord
              ? 'Palabra a palabra'
              : f.synced
              ? 'Sigue la canción'
              : 'Sin tiempos',
          _length(f, track),
        ]),
      ],
    ),
  );
  if (chosen == null) return;
  await model.use(track, chosen);
  if (model.current?.id != track.id) return;
  if (model.lyrics?.online != true && context.mounted) {
    notice(context, 'Se mantiene la tuya: la nueva no tiene tiempos');
  }
  if (!model.wanted) await model.toggle();
}

/// Con otra duración suele ser otra versión, y los tiempos no casan.
String _length(FoundLyrics found, Track track) {
  final off = (found.beyond(track).inMilliseconds / 1000).round();
  final text = length(found.duration.inMilliseconds);
  if (off.abs() <= 2) return '$text, igual que la tuya';
  final by = off.abs() < 60 ? '${off.abs()} s' : length(off.abs() * 1000);
  return '$text, $by ${off > 0 ? 'más larga' : 'más corta'}';
}
