import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;

import '../app/web.dart';
import '../app/words.dart';
import '../library/library_model.dart';
import '../player/player_model.dart';
import '../src/rust/api/library.dart';
import 'acoustid.dart';
import 'edition.dart';
import 'song_data.dart';
import 'song_files.dart';

/// Algo encontrado que falta por revisar: lo que rellena huecos y lo que cambiaría algo.
typedef Pending = ({
  Proposal proposal,
  List<Track> tracks,
  List<Change> fills,
  List<Change> others,
});

/// Corrige los datos de las canciones, con los de Internet o a mano, y los guarda en sus archivos.
///
/// Primero se corrige la biblioteca, que se ve al momento, y después el archivo. Si no se puede
/// cambiar, lo corregido se queda en la app.
class DataModel extends ChangeNotifier {
  DataModel(
    this._model,
    this._player,
    this.source,
    this.files,
    this.sound, {
    this.rest = const Duration(seconds: 30),
  }) {
    _player.released.addListener(_onReleased);
  }

  final LibraryModel _model;
  final PlayerModel _player;
  final DataSource source;
  final SongFiles files;
  final AcoustId sound;

  /// Lo que se espera cuando el servicio no da abasto.
  final Duration rest;

  static const _tries = 6;

  Library get _library => _model.library;
  bool _closed = false;

  /// Las corregidas que no lo están en su archivo.
  Set<int> unsaved = const {};

  /// Las corregidas también en su archivo.
  Set<int> saved = const {};

  /// Las que se estaban guardando cuando se cerró la app.
  Set<int> cut = const {};
  bool _looked = false;

  Set<int> get fixed => {...unsaved, ...saved};
  List<Pending> pending = const [];

  /// Buscando lo elegido.
  bool searching = false;
  bool _stop = false;
  int done = 0;
  int total = 0;
  final Queue<Int64List> _left = Queue();

  /// Lo que quedó sin buscar al parar.
  int get left => searching ? 0 : _left.length;

  /// Lo buscado que no aparece.
  List<List<Track>> missing = const [];

  /// Aplicando todo lo seguro, guardando o deshaciendo: cuántas van y cuántas son.
  ({int done, int total})? working;

  /// Lo que pasa, si no es lo normal.
  String? says;

  /// Lo que hay que contar cuando ya se ha salido de la pantalla.
  Stream<String> get news => _news.stream;
  final StreamController<String> _news = StreamController.broadcast();

  /// Aplicadas, a falta de que baje su carátula.
  final Set<Proposal> _coming = {};

  Future<void> load() async {
    // Solo al abrir: después, una a medias es la que se está guardando.
    if (!_looked) {
      _looked = true;
      cut = {...(await _library.cutShort()).inner};
    }
    unsaved = {...(await _library.unsaved()).inner};
    saved = {...(await _library.saved()).inner};
    final found = [
      for (final text in await _library.lookups())
        if (Proposal.parse(text) case final p?
            when !_coming.any((c) => c.values.keys.any(p.values.containsKey)))
          p,
    ];
    final tracks = {
      for (final t in await _tracks([for (final p in found) ...p.values.keys]))
        t.id: t,
    };
    pending = [
      for (final p in found)
        ?_pending(p, [for (final id in p.values.keys) ?tracks[id]]),
    ];
    _notify();
  }

  Future<List<Track>> _tracks(Iterable<int> ids) =>
      _library.tracksById(ids: Int64List.fromList([...ids]));

  static Pending? _pending(Proposal p, List<Track> tracks) {
    final all = changesFor(p, tracks);
    final one = (
      proposal: p,
      tracks: tracks,
      fills: [
        for (final c in all)
          if (!c.replaces) c,
      ],
      others: [
        for (final c in all)
          if (c.replaces && c.field != Field.cover) c,
      ],
    );
    return one.fills.isEmpty && one.others.isEmpty ? null : one;
  }

  Future<List<Edition>> search(List<Track> tracks, {String? words}) async {
    if (tracks.length > 1) return source.forAlbum(tracks, words: words);
    final track = tracks.single;
    final found = await source.forSong(track, words: words);
    if (words != null || !sound.ready) return found;
    // Si ya ha fallado, no se insiste con cada canción de la lista.
    if (searching && _soundFails != null) return found;
    if (found.any((e) => e.matches(track))) return found;
    try {
      return [...?await listen(track), ...found];
    } on WebException catch (e) {
      // Sin esto se sigue buscando igual. Se cuenta al terminar.
      _soundFails = '${e.message}.';
      return found;
    }
  }

  /// Por qué no se reconoce por el sonido, hasta la próxima búsqueda.
  String? _soundFails;

  /// Reconoce [track] por cómo suena. `null` si no se puede leer su formato.
  Future<List<Edition>?> listen(Track track) async {
    if (track.durationMs < 1000) return null;
    final print = await _library.fingerprint(id: track.id);
    if (print == null) return null;
    final ids = await sound.recordings(print, ms: track.durationMs);
    return ids.isEmpty ? const [] : source.forRecordings(track, ids);
  }

  Future<void> setSoundKey(String key) async {
    await sound.setUser(key);
    _soundFails = null;
    _notify();
  }

  // ── Corregir ───────────────────────────────────────────────────────

  /// Completa [changes]. Devuelve un aviso si algo no se pudo.
  ///
  /// Si la carátula aún no ha bajado no la espera: se pone sola al llegar.
  Future<String?> apply(Proposal proposal, List<Change> changes) async {
    final allowed = await files.ask([
      for (final t in {
        for (final c in changes)
          for (final i in c.items) i.track.id: i.track,
      }.values)
        t,
    ]);
    final answer = Completer<String?>();
    unawaited(() async {
      try {
        final said = await _apply(
          proposal,
          changes,
          allowed,
          onWait: () async {
            await _changed();
            answer.complete('La carátula se pondrá sola en cuanto llegue.');
          },
        );
        if (_closed) return;
        await _changed();
        if (!answer.isCompleted) return answer.complete(said);
        if (said != null) _news.add(said);
      } on Object catch (e, at) {
        if (answer.isCompleted) rethrow;
        answer.completeError(e, at);
      }
    }());
    return answer.future;
  }

  /// Lo demás se ve al momento; el archivo se guarda una sola vez, con la carátula ya puesta.
  Future<String?> _apply(
    Proposal proposal,
    List<Change> changes,
    bool allowed, {
    Future<void> Function()? onWait,
  }) async {
    final ids = [...proposal.values.keys];
    final byTrack = <int, Map<Field, String>>{};
    Change? cover;
    for (final c in changes) {
      if (c.field == Field.cover) {
        cover = c;
        continue;
      }
      for (final (:track, :to) in c.items) {
        (byTrack[track.id] ??= {})[c.field] = to;
      }
    }
    await _correct(byTrack, null);
    String? said;
    var again = false;
    if (cover != null) {
      _coming.add(proposal);
      // Si se cierra la app antes de que llegue, sigue pendiente.
      await _keep(ids, proposal.onlyCover());
      Uint8List? bytes;
      try {
        final asked = source.cover(proposal.group);
        bytes = await asked.timeout(
          const Duration(milliseconds: 500),
          onTimeout: () async {
            await onWait?.call();
            return asked;
          },
        );
        if (bytes == null) said = 'No se ha encontrado su carátula.';
      } on WebException catch (e) {
        again = !cover.replaces;
        said =
            'Sin carátula: ${e.message}.'
            '${again ? ' Sigue en «Datos de la música».' : ''}';
      }
      // Mientras tanto se ha vuelto atrás, o se ha cerrado la app.
      if (!_coming.remove(proposal) || _closed) return null;
      if (bytes != null) {
        final art = await _library.storeCover(bytes: bytes);
        if (art == null) {
          said = _badImage;
        } else {
          final only = {
            for (final i in cover.items) i.track.id: {Field.cover: ''},
          };
          await _correct(only, art);
          for (final id in only.keys) {
            byTrack[id] ??= const {};
          }
        }
      }
    }
    if (!again) await _keep(ids, null);
    return _joined([said, await _save(byTrack.keys, allowed: allowed)]);
  }

  static const _badImage = 'Esa imagen no se puede usar.';

  /// Pone [values], y [cover] si la hay, en todas. Un valor vacío quita lo que hubiera.
  Future<String?> edit(
    List<Track> tracks,
    Map<Field, String> values, {
    Uint8List? cover,
  }) async {
    final allowed = await files.ask(tracks);
    final all = {...values, if (cover != null) Field.cover: ''};
    final art = cover == null ? null : await _library.storeCover(bytes: cover);
    final byTrack = {for (final t in tracks) t.id: all};
    await _correct(byTrack, art);
    final said = _joined([
      if (cover != null && art == null) _badImage,
      await _save(byTrack.keys, allowed: allowed),
    ]);
    await _changed();
    return said;
  }

  /// Corrige la biblioteca. Los archivos van aparte, con [_save].
  Future<void> _correct(
    Map<int, Map<Field, String>> byTrack,
    (String, int)? art,
  ) async {
    if (byTrack.isEmpty) return;
    int? number(String? text) =>
        text == null ? null : int.tryParse(text)?.clamp(0, 9999) ?? 0;
    await _library.fixTracks(
      fixes: [
        for (final MapEntry(key: id, value: to) in byTrack.entries)
          Fix(
            id: id,
            title: to[Field.title],
            artist: to[Field.artist],
            album: to[Field.album],
            albumArtist: to[Field.albumArtist],
            genre: to[Field.genre],
            year: number(to[Field.year]),
            trackNo: number(to[Field.trackNo]),
            discNo: number(to[Field.discNo]),
            cover: to.containsKey(Field.cover) ? art?.$1 : null,
            color: to.containsKey(Field.cover) ? art?.$2 : null,
          ),
      ],
    );
    missing = [
      for (final m in missing)
        if (!m.any((t) => byTrack.containsKey(t.id))) m,
    ];
  }

  /// Deja [ids] como estaban antes de corregir nada, también en sus archivos.
  Future<String?> undo(Iterable<int> ids) => _busy(() async {
    final all = [...ids];
    for (final p in [..._coming]) {
      if (!all.any(p.values.containsKey)) continue;
      _coming.remove(p);
      await _keep([...p.values.keys], null);
    }
    final inFile = await _tracks(all.where(saved.contains));
    final allowed = inFile.isEmpty || await files.ask(inFile);
    await _library.undoFixes(ids: Int64List.fromList(all));
    all.forEach(_later.remove);
    return _save(
      [for (final t in inFile) t.id],
      allowed: allowed,
      restore: true,
      counted: true,
    );
  });

  // ── En los archivos ────────────────────────────────────────────────

  Future<void> _work = Future.value();

  /// Los que esperan a que cambie la canción, y si es para dejar el archivo de antes.
  final Map<int, bool> _later = {};

  /// Devuelve un aviso si alguno no se pudo.
  Future<String?> _save(
    Iterable<int> ids, {
    required bool allowed,
    bool restore = false,
    bool counted = false,
  }) async {
    final list = [...ids];
    final failed = <Outcome, int>{};
    var waiting = 0;
    for (final (i, id) in list.indexed) {
      if (_closed || !allowed) break;
      if (files.inPlace && _player.holds(id)) {
        _later[id] = restore;
        waiting++;
        continue;
      }
      final said = await _put(id, restore: restore);
      if (said != Outcome.done && said != Outcome.nothing) {
        failed.update(said, (n) => n + 1, ifAbsent: () => 1);
      }
      if (counted) {
        working = (done: i + 1, total: list.length);
        _notify();
      }
    }
    if (list.isEmpty) return null;
    if (!allowed) {
      return restore
          ? 'Sin permiso, los archivos se quedan como están.'
          : 'Sin permiso para cambiar los archivos: queda solo en la app.';
    }
    String kept(int n) => restore
        ? '${songs(n)} sin cambiar'
        : n == 1
        ? '1 canción queda solo en la app'
        : '${songs(n)} quedan solo en la app';
    return _joined([
      for (final MapEntry(key: why, value: n) in failed.entries)
        switch (why) {
          Outcome.format => '${kept(n)}: su formato no guarda datos.',
          Outcome.changed =>
            '${kept(n)}: otro programa modificó el archivo después.',
          Outcome.broken => '${kept(n)}: el archivo no quedaba bien.',
          _ =>
            '${kept(n)}: el archivo está en uso, es de solo lectura o '
                'no hay sitio.',
        },
      if (waiting > 0) 'Lo que suena se guardará al cambiar de canción.',
    ]);
  }

  /// De uno en uno, venga de donde venga.
  Future<Outcome> _put(int id, {required bool restore}) {
    final made = _work.then((_) async {
      try {
        final said = await files.put(_library, id, restore: restore);
        if (said == Outcome.done) cut = {...cut}..remove(id);
        return said;
      } on Object catch (e) {
        debugPrint('No se pudo guardar $id: $e');
        return Outcome.broken;
      }
    });
    _work = made;
    return made;
  }

  void _onReleased() {
    final free = [
      for (final MapEntry(key: id, value: restore) in _later.entries)
        if (!_player.holds(id)) (id, restore),
    ];
    if (free.isEmpty) return;
    for (final (id, _) in free) {
      _later.remove(id);
    }
    // Sin preguntar otra vez: si el permiso ya no vale, se queda en la app.
    unawaited(() async {
      for (final (id, restore) in free) {
        await _put(id, restore: restore);
      }
      if (!_closed) await _changed();
    }());
  }

  /// Lleva el archivo de [track] a la papelera, o lo borra [forever]. `null` si el usuario no ha querido.
  Future<Discarded?> remove(Track track, {bool forever = false}) async {
    // De uno en uno, como al guardar: puede ser el mismo archivo. Y donde esté ahora.
    final job = _work.then((_) async {
      final now = (await _tracks([track.id])).firstOrNull;
      return now == null
          ? null
          : files.discard(_library, now, forever: forever);
    });
    _work = job.then((_) {}, onError: (_) {});
    final said = await job;
    if (said == null || !said.gone) return said;
    _later.remove(track.id);
    await _player.drop({track.id});
    await _model.refresh();
    await load();
    return said;
  }

  /// Guarda en sus archivos lo que solo está en la app, y termina lo que se quedó a medias.
  Future<void> saveAll() => _busy(() async {
    final tracks = await _tracks({...cut, ...unsaved});
    final allowed = await files.ask(tracks);
    final (again, back) = (
      [
        for (final t in tracks)
          if (unsaved.contains(t.id)) t.id,
      ],
      [
        for (final t in tracks)
          if (!unsaved.contains(t.id)) t.id,
      ],
    );
    return _joined([
      await _save(back, allowed: allowed, restore: true),
      await _save(again, allowed: allowed, counted: true),
    ]);
  });

  /// Algo largo, de uno en uno. Lo que diga queda en [says], y se devuelve.
  Future<String?> _busy(Future<String?> Function() job) async {
    if (working != null) return null;
    working = (done: 0, total: 0);
    says = null;
    _notify();
    try {
      return says = await job();
    } finally {
      working = null;
      if (!_closed) await _changed();
    }
  }

  static String? _joined(List<String?> parts) {
    final all = parts.nonNulls.join(' ');
    return all.isEmpty ? null : all;
  }

  final Set<int> _discarded = {};

  Future<void> discard(Pending one) async {
    _discarded.add(one.tracks.first.id);
    await _keep([...one.proposal.values.keys], null);
    await load();
  }

  Future<void> _keep(List<int> ids, Proposal? found) => _library.saveLookup(
    ids: Int64List.fromList(ids),
    atMs: DateTime.now().millisecondsSinceEpoch,
    found: found?.toJson(),
  );

  Future<void> _changed() async {
    await load();
    _model.changed();
    await _player.refresh();
  }

  /// Lo que coincide sin dudas y rellena algo.
  List<Pending> get sure => [
    for (final p in pending)
      if (p.proposal.sure && p.fills.isNotEmpty) p,
  ];

  /// Todo lo que coincide sin dudas, de una vez.
  Future<void> applySure() => _busy(() async {
    final all = sure;
    final allowed = await files.ask([
      for (final t in {
        for (final p in all)
          for (final c in p.fills)
            for (final i in c.items) i.track.id: i.track,
      }.values)
        t,
    ]);
    final said = <String>{};
    var ready = 0;
    working = (done: 0, total: all.length);
    // Todas a la vez: las carátulas tardan, y se bajan varias juntas.
    await Future.wait([
      for (final p in all)
        _apply(p.proposal, p.fills, allowed).then((s) {
          if (s != null) said.add(s);
          pending = [...pending]..remove(p);
          working = (done: ++ready, total: all.length);
          _notify();
        }),
    ]);
    return _joined([...said.take(3)]);
  });

  // ── Buscar ─────────────────────────────────────────────────────────

  void stop() {
    _stop = true;
    _notify();
  }

  bool get stopping => searching && _stop;

  /// Cuántas se buscan a la vez: el servicio admite una consulta por segundo, pero tarda bastante
  /// más en responderla.
  static const _lanes = 3;

  /// Por qué se ha dejado de buscar.
  String? _down;

  /// Busca los datos de [ids], por álbumes. Si ya se está buscando, se suman.
  Future<void> searchIn(Iterable<int> ids) async {
    final groups = await _library.groups(ids: Int64List.fromList([...ids]));
    if (!searching) {
      _left.clear();
      done = total = 0;
      missing = const [];
    }
    _left.addAll(groups);
    total += groups.length;
    await resume();
  }

  /// Sigue con lo que quede. Lo encontrado se guarda y se puede aplicar mientras tanto.
  Future<void> resume() async {
    _stop = false;
    if (searching) return _notify();
    searching = true;
    says = _down = _soundFails = null;
    _notify();
    // Las carátulas vienen de otro sitio: se miran a la vez, sin frenar lo demás.
    final covers = <Future<void>>[];
    Future<void> lane() async {
      while (_left.isNotEmpty && !_ending) {
        final ids = _left.removeFirst();
        if (!await _lookUp(ids, covers)) return _left.addFirst(ids);
        done++;
        _notify();
      }
    }

    try {
      await Future.wait([for (var i = 0; i < _lanes; i++) lane()]);
      if (!_stop) await covers.wait;
    } finally {
      searching = false;
      says = _down ?? _soundFails;
      _notify();
    }
  }

  bool get _ending => _stop || _closed || _down != null;

  /// Busca juntas las de [ids]. `false` si no se pudo preguntar.
  Future<bool> _lookUp(Int64List ids, List<Future<void>> covers) async {
    final tracks = await _library.tracksById(ids: ids);
    if (tracks.isEmpty) return true;
    final lost = <Track>[];
    Future<bool> look(List<Track> some) async {
      final (:asked, :found) = await _patiently(some);
      if (!asked) return false;
      await _keep([for (final t in some) t.id], found);
      if (found == null) {
        lost.addAll(some);
      } else {
        _show(found, some);
        if (some.any((t) => t.cover == null)) {
          covers.add(_addCover(found, some));
        }
      }
      return true;
    }

    if (!await look(tracks)) return false;
    // Un álbum que no aparece puede ser una carpeta con canciones de varios.
    if (lost.isNotEmpty && tracks.length > 1) {
      lost.clear();
      says =
          '«${tracks.first.album}» no aparece: busco sus canciones '
          'de una en una.';
      _notify();
      for (final t in tracks) {
        if (!await look([t])) return false;
      }
      says = null;
    }
    missing = [
      ...missing,
      if (lost.length == tracks.length) tracks else for (final t in lost) [t],
    ];
    return true;
  }

  /// Si el servicio falla se espera un rato, y al final se deja para otro momento.
  Future<({bool asked, Proposal? found})> _patiently(List<Track> tracks) async {
    for (var i = 1; !_ending; i++) {
      try {
        final found = await _find(tracks);
        says = null;
        return (asked: true, found: found);
      } on WebException catch (e) {
        if (i == _tries) {
          _down = '${e.message}. Puedes seguir más tarde donde se quedó.';
          break;
        }
        says = '${e.message}. Sigo en un momento.';
        _notify();
        final until = DateTime.now().add(rest * i);
        while (!_ending && DateTime.now().isBefore(until)) {
          await Future<void>.delayed(
            Duration(milliseconds: min(500, rest.inMilliseconds)),
          );
        }
      }
    }
    return (asked: false, found: null);
  }

  Future<Proposal?> _find(List<Track> tracks) async {
    final best = (await search(tracks)).firstOrNull;
    if (best == null) return null;
    final found = propose(tracks, await source.complete(best));
    if (best.heard) return found;
    // Con títulos que no se parecen no merece la pena ni preguntar.
    final alike = tracks.where((t) {
      final title = found.values[t.id]?[Field.title];
      return title != null && named(t, title);
    });
    return alike.length * 2 < tracks.length ? null : found;
  }

  /// Pone [found] en la lista, en lugar de lo que hubiera de esas canciones.
  void _show(Proposal found, List<Track> tracks) {
    final ids = {for (final t in tracks) t.id};
    bool same(Pending p) => p.tracks.any((t) => ids.contains(t.id));
    final at = pending.indexWhere(same);
    final rest = [...pending.where((p) => !same(p))];
    if (_pending(found, tracks) case final one?) {
      rest.insert(at < 0 ? rest.length : min(at, rest.length), one);
    }
    pending = rest;
    _notify();
  }

  Future<void> _addCover(Proposal found, List<Track> tracks) async {
    try {
      if (!await source.hasCover(found.group)) return;
    } on WebException {
      return;
    }
    final ids = [for (final t in tracks) t.id];
    if (_closed || _discarded.contains(ids.first)) return;
    // Lo demás ya se ha podido aplicar.
    final only = fixed.contains(ids.first);
    final more = only ? found.onlyCover() : found.withCover();
    await _keep(ids, more);
    _show(more, only ? await _tracks(ids) : tracks);
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _player.released.removeListener(_onReleased);
    unawaited(_news.close());
    super.dispose();
  }
}
