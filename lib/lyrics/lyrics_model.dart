import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/settings.dart';
import '../player/player_model.dart';
import '../src/rust/api/library.dart';
import 'lrclib.dart';
import 'lyrics_folder.dart';

/// La letra de lo que suena.
class LyricsModel extends ChangeNotifier {
  LyricsModel(
    this._library,
    this._player,
    this._settings, {
    required this.online,
    this.readFile = readLyricsFile,
    this.settled = const Duration(seconds: 4),
  }) {
    _player.addListener(_follow);
    _follow();
  }

  static const _key = 'letra';
  static const _autoKey = 'letraInternet';

  /// Cuándo se vuelve a buscar sola una que no estaba.
  static const _retry = Duration(days: 30);
  static const _never = 8640000000000000;

  final Library _library;
  final PlayerModel _player;
  final Settings _settings;
  final Lrclib online;
  final Future<Uint8List?> Function(String song) readFile;

  /// Lo que tiene que sonar antes de buscarla sola: al pasar canciones no se pregunta por todas.
  final Duration settled;

  /// `null` si no tiene.
  Lyrics? lyrics;

  /// Cuánto se retrasa; negativo, se adelanta.
  Duration delay = Duration.zero;

  Track? _track;
  Track? get current => _track;
  bool _closed = false;

  /// Falta la letra y se puede buscar sola.
  bool _missing = false;
  Timer? _wait;

  /// Si las que faltan se buscan solas en Internet.
  bool get auto => _settings[_autoKey] == 'si';

  Future<void> setAuto(bool on) async {
    final saving = _settings.set(_autoKey, on ? 'si' : 'no');
    notifyListeners();
    _watch();
    await saving;
  }

  /// Si se quiere ver la letra. Vale para todas las canciones.
  bool get wanted => _settings[_key] == 'si';

  /// Las canciones sin letra enseñan la carátula aunque se quiera ver.
  bool get showing => wanted && lyrics != null;

  Future<void> toggle() async {
    final saving = _settings.set(_key, wanted ? 'no' : 'si');
    notifyListeners();
    await saving;
  }

  void _follow() {
    final track = _player.current;
    if (track?.id == _track?.id) return _watch();
    _track = track;
    _missing = false;
    _wait?.cancel();
    unawaited(reload());
  }

  Future<void> reload() async {
    final track = _track;
    Lyrics? found;
    var delay = 0;
    if (track != null) {
      try {
        found = await _library.lyrics(
          id: track.id,
          path: track.path,
          given: await readFile(track.path),
        );
        delay = await _library.lyricsDelay(id: track.id);
      } catch (e) {
        // Sin letra la música sigue igual.
        debugPrint('No se pudo leer la letra: $e');
      }
    }
    if (_closed || track?.id != _track?.id) return;
    lyrics = found;
    this.delay = Duration(milliseconds: delay);
    _missing = track != null && found == null;
    notifyListeners();
    _watch();
  }

  void _watch() {
    if (!auto || !_missing || !_player.playing) return _wait?.cancel();
    if (_wait?.isActive ?? false) return;
    _wait = Timer(settled, () => unawaited(_findAlone()));
  }

  Future<void> _findAlone() async {
    final track = _track;
    if (track == null || !Lrclib.canMatch(track)) return;
    _missing = false;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (await _library.onlineLyricsDue(id: track.id, nowMs: now)) {
        await match(track);
      }
    } catch (e) {
      // Nadie la ha pedido: no se molesta. Se intentará otro día.
      debugPrint('No se pudo buscar la letra: $e');
    }
  }

  /// Busca la de esta misma grabación y, si está, la guarda.
  Future<FoundLyrics?> match(Track track) async {
    final found = await online.exact(track);
    if (found == null) {
      final later = DateTime.now().add(_retry).millisecondsSinceEpoch;
      await _keep(track, null, later);
    } else {
      await use(track, found);
    }
    return found;
  }

  Future<List<FoundLyrics>> search(String words, Track track) =>
      online.search(words, track);

  Future<void> use(Track track, FoundLyrics found) =>
      _keep(track, found.instrumental ? null : found.text, _never);

  /// Y no vuelve a aparecer sola.
  Future<void> removeOnline(Track track) => _keep(track, null, _never);

  Future<void> _keep(Track track, String? text, int again) async {
    await _library.setOnlineLyrics(id: track.id, text: text, againMs: again);
    // El ajuste de tiempos era de la letra anterior.
    if (text != null) await _library.setLyricsDelay(id: track.id, ms: 0);
    if (track.id == _track?.id) await reload();
    if (track.id == _track?.id) _missing = false;
  }

  /// El texto de la que tiene, para corregirlo.
  Future<String?> textOf(Track track) async => _library.lyricsText(
    id: track.id,
    path: track.path,
    given: await readFile(track.path),
  );

  /// Lo que hay en un archivo de letra, o `null` si no lo es.
  Future<String?> read(Uint8List bytes) => _library.readLyrics(bytes: bytes);

  /// Guarda la que escribe el usuario, que manda sobre las demás. Con [other] es una nueva, y no
  /// la de antes corregida. `false` si no se puede leer.
  Future<bool> write(Track track, String text, {required bool other}) async {
    if (!await _library.setOwnLyrics(id: track.id, text: text)) return false;
    if (other) await _library.setLyricsDelay(id: track.id, ms: 0);
    if (track.id == _track?.id) await reload();
    return true;
  }

  /// Quita la escrita por el usuario, y vuelve la que hubiera.
  Future<void> removeOwn(Track track) async {
    await _library.setOwnLyrics(id: track.id);
    if (track.id == _track?.id) await reload();
  }

  Future<void> setDelay(Duration to) async {
    final track = _track;
    if (track == null) return;
    delay = to;
    notifyListeners();
    await _library.setLyricsDelay(id: track.id, ms: to.inMilliseconds);
  }

  /// La línea que toca, o -1 antes de la primera.
  int lineAt(Duration now) {
    final lines = lyrics?.lines ?? const [];
    final ms = (now - delay).inMilliseconds;
    var low = 0, high = lines.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      lines[middle].startMs <= ms ? low = middle + 1 : high = middle;
    }
    return low - 1;
  }

  @override
  void dispose() {
    _closed = true;
    _wait?.cancel();
    _player.removeListener(_follow);
    super.dispose();
  }
}
