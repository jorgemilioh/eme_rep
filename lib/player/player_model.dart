import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;

import '../src/rust/api/library.dart';
import 'audio_engine.dart';
import 'play_queue.dart';

/// Lo que suena y la cola, para la interfaz.
class PlayerModel extends ChangeNotifier {
  PlayerModel(this.engine, this.library, this.coversDir) {
    engine.current.addListener(_onCurrent);
    engine.playing.addListener(_onPlaying);
    position.addListener(_since.reset);
    _since.start();
    _subs = [
      engine.position.listen(_onPosition),
      engine.errors.listen(_onError),
      engine.skips.listen(
        (s) => unawaited(s == SystemSkip.next ? next() : previous()),
      ),
    ];
  }

  final AudioEngine engine;
  final Library library;
  final String coversDir;

  final PlayQueue queue = PlayQueue();
  Track? get current => queue.current?.track;
  bool get playing => engine.playing.value;

  /// Por dónde va lo que suena.
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  /// Lo que hace que cambió [position].
  final Stopwatch _since = Stopwatch();

  /// Por dónde va ahora mismo: el motor solo avisa unas pocas veces por segundo.
  Duration get now {
    if (!playing) return position.value;
    const most = Duration(seconds: 1);
    final passed = _since.elapsed;
    return position.value + (passed < most ? passed : most) * speed.value;
  }

  static const minSpeed = .5;
  static const maxSpeed = 3.0;

  /// A la que suena ahora mismo.
  final ValueNotifier<double> speed = ValueNotifier(1);

  /// La que se queda puesta, también para las canciones que siguen, hasta cerrar la app.
  final ValueNotifier<double> keptSpeed = ValueNotifier(1);

  /// Con [keep], se queda; si no, dura hasta [releaseSpeed].
  Future<void> setSpeed(double to, {bool keep = false}) async {
    to = to.clamp(minSpeed, maxSpeed);
    if (keep) keptSpeed.value = to;
    if (to == speed.value) return;
    // Lo que ha pasado desde el último aviso del motor fue a la velocidad de antes.
    position.value = now;
    _since.reset();
    speed.value = to;
    await engine.setSpeed(to);
  }

  Future<void> releaseSpeed() => setSpeed(keptSpeed.value);

  /// A dónde se acaba de saltar, hasta que el motor llega.
  Duration? _target;
  final Stopwatch _sinceSeek = Stopwatch();

  /// Lo que dura, medido por el motor o, si aún no lo sabe, según el archivo.
  Duration get total {
    final measured = engine.duration.value;
    if (measured > Duration.zero) return measured;
    return Duration(milliseconds: current?.durationMs ?? 0);
  }

  /// Canciones que no se pudieron reproducir. La cola sigue sola.
  Stream<Track> get failed => _failed.stream;
  final StreamController<Track> _failed = StreamController.broadcast();

  late final List<StreamSubscription<void>> _subs;

  // El motor recibe las órdenes de una en una; si llegan varias seguidas, vale la última.
  ({bool play, Duration start})? _wanted;
  bool _neighbors = false;
  bool _syncing = false;
  bool _closed = false;

  /// Lo último que se pidió. Tras un fallo el motor se para solo, y no dice si iba a sonar.
  bool _play = true;

  /// Al cambiar de canción, si estaba en pausa, sigue en pausa.
  bool get _keep => _syncing ? _play : playing;

  int _lastKey = 0;
  int? _key;
  final Map<int, Entry> _loaded = {};

  /// Fallos seguidos, para no dar vueltas si falta toda la música.
  int _failures = 0;

  /// Lo último que sonó de verdad.
  Entry? _sounded;

  Duration _heard = Duration.zero;
  bool _counted = false;
  Timer? _saving;

  /// Con la app a la vista se guarda más a menudo; oculta, se ahorra batería.
  bool hidden = false;
  Duration _saved = Duration.zero;

  /// La lista desde la que se puso la cola, como la llama `listOf`.
  String? _list;

  /// La última que se apuntó en [_list].
  Entry? _noted;

  /// Cambia cuando una lista tiene otra última canción, que es su portada.
  final ValueNotifier<int> faces = ValueNotifier(0);

  /// Pone [tracks] como cola. Sin [index], empieza por la primera, o por una al azar en aleatorio.
  /// [list] es de dónde sale, si es de una lista.
  Future<void> play(List<Track> tracks, [int? index, String? list]) async {
    if (tracks.isEmpty) return;
    _list = list;
    queue.set(
      tracks,
      index ?? (queue.shuffled ? Random().nextInt(tracks.length) : 0),
    );
    _failures = 0;
    _saveQueue();
    await _go(queue.at);
  }

  Future<void> toggle() => playing ? engine.pause() : engine.play();

  Future<void> next() async => _go(queue.after(ended: false), play: _keep);

  /// Vuelve al principio y, si está empezando, a la anterior.
  Future<void> previous() async {
    final to = queue.before();
    if (to == null || position.value > const Duration(seconds: 3)) {
      return seek(Duration.zero);
    }
    await _go(to, play: _keep);
  }

  Future<void> jump(int index) => _go(index);

  Future<void> seek(Duration to) async {
    if (current == null) return;
    position.value = _target = to;
    _sinceSeek
      ..reset()
      ..start();
    await engine.seek(to);
  }

  Future<void> toggleShuffle() {
    queue.shuffled ? queue.unshuffle() : queue.shuffle();
    return _queueChanged();
  }

  Future<void> cycleRepeat() {
    queue.repeat =
        Repeat.values[(queue.repeat.index + 1) % Repeat.values.length];
    return _queueChanged();
  }

  Future<void> playNext(List<Track> tracks) =>
      current == null ? play(tracks) : _edit(() => queue.playNext(tracks));

  Future<void> addToQueue(List<Track> tracks) =>
      current == null ? play(tracks) : _edit(() => queue.add(tracks));

  Future<void> move(int from, int to) => _edit(() => queue.move(from, to));

  Future<void> removeAt(int index) async {
    final sounding = index == queue.at;
    final last = index == queue.length - 1;
    queue.removeAt(index);
    if (queue.length == 0 || !sounding) return _queueChanged();
    _saveQueue();
    // Si era la última de la cola, no hay nada más que poner: se queda en la anterior, parada.
    await _go(queue.at, play: playing && !last);
  }

  /// Quita de la cola las canciones que ya no están, las veces que salgan.
  Future<void> drop(Set<int> ids) async {
    if (!queue.entries.any((e) => ids.contains(e.track.id))) return;
    queue.removeOthers((e) => ids.contains(e.track.id));
    await (ids.contains(current?.id) ? removeAt(queue.at) : _queueChanged());
  }

  Future<void> _edit(void Function() change) {
    change();
    return _queueChanged();
  }

  Future<void> _queueChanged() async {
    if (queue.length == 0) {
      _key = null;
      _loaded.clear();
      await engine.pause();
    }
    _saveQueue();
    _neighbors = true;
    notifyListeners();
    await _sync();
  }

  Future<void> _go(
    int? index, {
    bool play = true,
    Duration start = Duration.zero,
  }) async {
    if (index == null || index >= queue.length) return;
    queue.at = index;
    _play = play;
    _wanted = (play: play, start: start);
    _started(start);
    await _sync();
  }

  void _started(Duration start) {
    _target = null;
    position.value = start;
    _heard = Duration.zero;
    _counted = false;
    _savePosition();
    notifyListeners();
  }

  Future<void> _sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      while (!_closed) {
        final entry = queue.current;
        if (entry == null) break;
        if (_wanted case final wanted?) {
          _wanted = null;
          _neighbors = true;
          _loaded.clear();
          final item = _load(entry);
          _key = item.key;
          await engine.open(item, play: wanted.play, start: wanted.start);
        } else if (_neighbors) {
          _neighbors = false;
          _loaded.removeWhere((key, _) => key < (_key ?? 0));
          final [before, after] = [
            for (final i in [queue.before(), queue.after(ended: true)])
              i == null ? null : _load(queue[i]),
          ];
          await engine.setNeighbors(before, after);
        } else {
          break;
        }
      }
    } catch (_) {
      // Al cerrar la app, el motor puede irse a mitad de una orden.
      if (!_closed) rethrow;
    } finally {
      _syncing = false;
      // Al final: a la mitad aún no se sabe cuál será la siguiente.
      if (!_closed) released.value++;
    }
  }

  EngineItem _load(Entry entry) {
    final t = entry.track;
    _loaded[++_lastKey] = entry;
    return EngineItem(
      key: _lastKey,
      path: t.path,
      title: t.title,
      artist: t.artist,
      album: t.album,
      cover: t.cover == null ? null : '$coversDir/${t.cover}_l.jpg',
    );
  }

  /// El motor pasó solo a la siguiente.
  void _onCurrent() {
    final key = engine.current.value;
    if (key == null || key == _key || _wanted != null) return;
    final entry = _loaded[key];
    if (entry == null) return;
    _key = key;
    final index = queue.indexOf(entry);
    if (index >= 0) queue.at = index;
    _started(Duration.zero);
    _neighbors = true;
    unawaited(_sync());
  }

  void _onPlaying() {
    _since.reset();
    playing ? _play = true : _savePosition();
    notifyListeners();
  }

  void _onPosition(Duration now) {
    if (_wanted != null || current == null) return;
    if (_target case final target?) {
      // Aún llegan avisos de antes del salto.
      if ((now - target).abs() > const Duration(seconds: 1) &&
          _sinceSeek.elapsed < const Duration(milliseconds: 800)) {
        return;
      }
      _target = null;
    }
    final step = now - position.value;
    position.value = now;
    // Más de dos segundos de reloj es un salto.
    if (step <= Duration.zero ||
        step > const Duration(seconds: 2) * max(1, speed.value)) {
      return;
    }
    _failures = 0;
    _sounded = queue.current;
    _note();
    _heard += step;
    // Cuenta como escuchada a los 30 segundos, o a la mitad si es más corta.
    final enough = min(30000, current!.durationMs ~/ 2);
    if (!_counted && _heard.inMilliseconds >= enough) {
      _counted = true;
      unawaited(
        library.addPlay(
          id: current!.id,
          atMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    final every = Duration(seconds: hidden ? 30 : 5);
    if ((now - _saved).abs() > every) _savePosition();
  }

  void _note() {
    final entry = queue.current;
    final list = _list;
    if (list == null || entry == null || identical(entry, _noted)) return;
    _noted = entry;
    unawaited(
      library.heardInList(list: list, track: entry.track.id).then((changed) {
        if (changed && !_closed) faces.value++;
      }),
    );
  }

  void _onError(int key) {
    final entry = _loaded[key];
    if (entry == null) return;
    _failed.add(entry.track);
    // El motor ya puede haber pasado a la siguiente por su cuenta.
    if (key < (_key ?? 0) || _wanted != null) return;
    // Si falla la siguiente al ir a entrar, no llega a ser la actual: se salta desde ella.
    final index = queue.indexOf(entry);
    if (index < 0) return;
    final was = queue.at;
    queue.at = index;
    final to = queue.after(ended: false);
    if (++_failures >= min(queue.length, 20) || to == null) {
      queue.at = was;
      unawaited(engine.pause());
      // El motor se queda vacío: se deja lista la última que sonó, para poder seguir.
      final sounded = _sounded;
      final back = sounded == null ? -1 : queue.indexOf(sounded);
      if (back >= 0) unawaited(_go(back, play: false));
    } else {
      unawaited(_go(to, play: _play));
    }
  }

  // ── Sesión ─────────────────────────────────────────────────────────

  /// Cambia cuando el motor puede haber soltado algún archivo.
  final ValueNotifier<int> released = ValueNotifier(0);

  /// Si el motor tiene abierto su archivo, o está por abrirlo.
  bool holds(int id) => _loaded.values.any((e) => e.track.id == id);

  /// Vuelve a leer los datos de la cola, por si se han corregido.
  Future<void> refresh() async {
    final entries = {...queue.entries, ...queue.natural};
    final fresh = {
      for (final t in await library.tracksById(
        ids: Int64List.fromList([
          for (final id in {for (final e in entries) e.track.id}) id,
        ]),
      ))
        t.id: t,
    };
    for (final e in entries) {
      e.track = fresh[e.track.id] ?? e.track;
    }
    notifyListeners();
  }

  /// Deja la cola como estaba al cerrar la app, en pausa.
  Future<void> restore() async {
    final session = await library.session();
    if (session == null || queue.length > 0) return;
    final tracks = {
      for (final t in await library.tracksById(ids: session.queue)) t.id: t,
    };
    if (queue.length > 0) return;
    // Lo que ya no esté se salta.
    final entries = <Entry>[];
    final byId = <int, List<Entry>>{};
    var at = 0;
    var kept = false;
    for (final (i, id) in session.queue.inner.indexed) {
      if (i == session.at) at = entries.length;
      final track = tracks[id];
      if (track == null) continue;
      if (i == session.at) kept = true;
      final entry = Entry(track);
      entries.add(entry);
      (byId[id] ??= []).add(entry);
    }
    if (entries.isEmpty) return;
    final natural = session.unshuffled.isEmpty
        ? null
        : [
            for (final id in session.unshuffled.inner)
              if (byId[id] case final left? when left.isNotEmpty)
                left.removeAt(0),
          ];
    _list = session.list;
    queue
      ..repeat = Repeat.values.elementAtOrNull(session.repeat) ?? Repeat.off
      ..restore(entries, natural, min(at, entries.length - 1));
    await _go(
      queue.at,
      play: false,
      start: kept ? Duration(milliseconds: session.positionMs) : Duration.zero,
    );
  }

  void _saveQueue() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 400), () {
      _saving = null;
      unawaited(_writeQueue());
    });
  }

  Future<void> _writeQueue() {
    Int64List ids(List<Entry> list) =>
        Int64List.fromList([for (final e in list) e.track.id]);
    _saved = position.value;
    return library.saveSession(
      session: Session(
        queue: ids(queue.entries),
        unshuffled: ids(queue.natural),
        at: queue.at,
        positionMs: position.value.inMilliseconds,
        repeat: queue.repeat.index,
        list: _list,
      ),
    );
  }

  void _savePosition() {
    // Si la cola está por guardar, irá con ella.
    if (_saving != null || _closed) return;
    _saved = position.value;
    unawaited(
      library.savePosition(
        at: queue.at,
        positionMs: position.value.inMilliseconds,
      ),
    );
  }

  /// Guarda ya lo pendiente, porque la app se cierra o se va a segundo plano.
  Future<void> flush() async {
    if (_saving == null) return _savePosition();
    _saving!.cancel();
    _saving = null;
    await _writeQueue();
  }

  @override
  void dispose() {
    _closed = true;
    _saving?.cancel();
    engine.current.removeListener(_onCurrent);
    engine.playing.removeListener(_onPlaying);
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_failed.close());
    position.dispose();
    faces.dispose();
    speed.dispose();
    keptSpeed.dispose();
    super.dispose();
  }
}
