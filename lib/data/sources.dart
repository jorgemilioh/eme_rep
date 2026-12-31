import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/web.dart';
import '../src/rust/api/library.dart';
import 'apple.dart';
import 'audiodb.dart';
import 'edition.dart';
import 'musicbrainz.dart';
import 'song_data.dart';

/// Lo que responde antes, primero: Apple Music para los datos y TheAudioDB para las carátulas.
/// MusicBrainz y Cover Art Archive tienen más, pero tardan: quedan para lo que falte.
class Sources implements DataSource {
  Sources({MusicBrainz? brainz, Apple? apple, AudioDb? covers})
    : _brainz = brainz ?? MusicBrainz(),
      _apple = apple ?? Apple(),
      _covers = covers ?? AudioDb() {
    _brainz.busy.addListener(_look);
  }

  final MusicBrainz _brainz;
  final Apple _apple;
  final AudioDb _covers;

  @override
  final ValueNotifier<bool> busy = ValueNotifier(false);

  /// Búsquedas que esperan a MusicBrainz.
  int _waiting = 0;

  void _look() => busy.value = _waiting > 0 && _brainz.busy.value;

  Future<T> _slowly<T>(Future<T> asked) {
    _waiting++;
    _look();
    return asked.whenComplete(() {
      _waiting--;
      _look();
    });
  }

  /// Lo que se espera a MusicBrainz cuando ya hay algo que enseñar.
  static const _patience = Duration(seconds: 8);

  @override
  Future<List<Edition>> forSong(Track track, {String? words}) => _search(
    fast: _apple.forSong(track, words: words),
    slow: () => _brainz.forSong(track, words: words),
    enough: (e) =>
        words == null &&
        _fits(e, track) &&
        // Puede haber un disco mejor que un recopilatorio.
        (e.kind.index < EditionKind.other.index ||
            bare(e.title) == bare(track.album)),
    some: (e) => words != null || _fits(e, track),
    rest: (e) => e.matches(track),
    rank: (all) => rankedForSong(all, track),
  );

  /// Si es la misma versión. Puede ser un vídeo, que dura algo más.
  static bool _fits(Edition e, Track track) {
    final ms = e.songs.first.ms;
    return e.matches(track) &&
        (ms == null ||
            track.durationMs == 0 ||
            (ms - track.durationMs).abs() <= 10000);
  }

  @override
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words}) =>
      _search(
        fast: _apple.forAlbum(tracks, words: words),
        slow: () => _brainz.forAlbum(tracks, words: words),
        enough: (e) => words == null && e.holds(tracks),
        some: (e) => words != null || e.holds(tracks),
        rest: (e) => e.holds(tracks),
        rank: (all) => rankedForAlbum(all, tracks),
      );

  /// Si lo primero de [fast] es [enough], no se pregunta a [slow]. Si no, se junta lo de los dos;
  /// con algo que sea [some] no se le espera tanto, y si falla vale también lo que sea [rest].
  Future<List<Edition>> _search({
    required Future<List<Edition>> fast,
    required Future<List<Edition>> Function() slow,
    required bool Function(Edition) enough,
    required bool Function(Edition) some,
    required bool Function(Edition) rest,
    required List<Edition> Function(List<Edition>) rank,
  }) async {
    var mine = const <Edition>[];
    try {
      mine = await fast;
    } on WebException {
      // MusicBrainz también lo sabe.
    }
    if (mine.isNotEmpty && enough(mine.first)) return mine;
    final usable = mine.any(some);
    final more = _slowly(slow());
    try {
      final all = await (usable ? more.timeout(_patience) : more);
      final seen = <(String, String, String, int)>{};
      return [
        for (final e in rank([...mine, ...all]))
          if (seen.add((
            bare(e.title),
            bare(e.artist),
            e.songs.isEmpty ? '' : bare(e.songs.first.title),
            e.songs.isEmpty ? e.count : 0,
          )))
            e,
      ];
    } on TimeoutException {
      more.ignore();
      return mine;
    } on WebException {
      if (usable || mine.any(rest)) return mine;
      rethrow;
    }
  }

  @override
  Future<List<Edition>> forRecordings(Track track, List<String> ids) =>
      _slowly(_brainz.forRecordings(track, ids));

  @override
  Future<Edition> complete(Edition e) => discOf(e.group) == null
      ? _slowly(_brainz.complete(e))
      : _apple.complete(e);

  // ── Carátulas ──────────────────────────────────────────────────────

  /// Dónde está la portada de los últimos discos, y las últimas pedidas: la que se enseña es la
  /// misma que se aplica después.
  late final _places = _Recent<Sleeve>(50, _find);
  late final _art = _Recent<Uint8List?>(6, _download);

  Future<Sleeve> _find(String group) async {
    final disc = discOf(group);
    Sleeve found = (art: null, group: null);
    try {
      found = await _covers.find(group);
    } on WebException {
      // Queda Cover Art Archive.
    }
    if (disc == null) return (art: found.art, group: group);
    if (found.art != null || found.group != null || isVarious(disc.artist)) {
      return found;
    }
    return (art: null, group: await _brainz.groupOf(disc));
  }

  @override
  Future<bool> hasCover(String group) async {
    final place = await _places[group];
    if (place.art != null) return true;
    final id = place.group;
    return id != null && await _brainz.hasCover(id);
  }

  @override
  Future<Uint8List?> cover(String group) => _art[group];

  Future<Uint8List?> _download(String group) async {
    final place = await _places[group];
    if (place.art case final art?) {
      try {
        if (await _covers.image(art) case final image?) return image;
      } on WebException {
        if (place.group == null) rethrow;
      }
    }
    final id = place.group;
    return id == null ? null : _brainz.cover(id);
  }
}

/// Las últimas respuestas a [_ask]. Un fallo no se recuerda.
class _Recent<T> {
  _Recent(this._most, this._ask);

  final int _most;
  final Future<T> Function(String) _ask;
  final Map<String, Future<T>> _all = {};

  Future<T> operator [](String key) {
    final asked = _all.remove(key) ?? _ask(key);
    _all[key] = asked;
    if (_all.length > _most) _all.remove(_all.keys.first);
    asked.then<void>(
      (_) {},
      onError: (_) {
        if (identical(_all[key], asked)) _all.remove(key);
      },
    );
    return asked;
  }
}
