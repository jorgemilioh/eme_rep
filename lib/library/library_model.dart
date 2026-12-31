import 'dart:async';

import 'package:flutter/foundation.dart';

import '../src/rust/api/library.dart';
import 'music_access.dart';

const allTracks = Filter(kind: FilterKind.all, value: '');

/// Cómo se llama en la base de datos la lista que enseña [filter], si es una lista.
String? listOf(Filter filter) => switch (filter.kind) {
  FilterKind.playlist => filter.value,
  FilterKind.liked ||
  FilterKind.history ||
  FilterKind.mostPlayed => filter.kind.name,
  _ => null,
};

enum LibraryStatus {
  /// Aún no se sabe si hay canciones.
  opening,
  ready,

  /// Falta elegir una carpeta (Windows).
  needsFolder,

  /// Falta el permiso de música (Android).
  needsPermission,
}

/// La biblioteca que ve la interfaz. Las listas se piden de nuevo cuando cambia [revision].
class LibraryModel extends ChangeNotifier {
  LibraryModel(
    this.library,
    this.coversDir, {
    this.requestAccess = requestMusicAccess,
    this.listSystemMusic = systemMusic,
  });

  final Library library;
  final String coversDir;
  final Future<bool> Function() requestAccess;
  final Future<List<String>?> Function() listSystemMusic;

  LibraryStatus status = LibraryStatus.opening;
  int count = 0;
  int revision = 0;

  /// Carpetas elegidas. En Android está vacía: la lista la da el sistema.
  List<String> roots = const [];

  /// Carpetas que el usuario no quiere ver.
  List<String> hidden = const [];

  /// Mientras se escanea; `total` es 0 hasta saber cuántas hay que leer.
  final ValueNotifier<({int done, int total})?> progress = ValueNotifier(null);
  Object? error;

  Future<void>? _scan;
  bool _again = false;
  bool _closed = false;

  Future<void> start() async {
    await _refresh();
    unawaited(rescan());
  }

  /// Pone la biblioteca al día. Si ya hay un escaneo, lo para y empieza otro.
  Future<void> rescan() {
    if (_scan case final running?) {
      _again = true;
      library.stopScan();
      return running;
    }
    return _scan = _scanAll().whenComplete(() => _scan = null);
  }

  Future<void> _scanAll() async {
    do {
      _again = false;
      error = null;
      try {
        await _scanOnce();
      } catch (e) {
        error = e;
        _notify();
      }
    } while (_again && !_closed);
    if (!_closed) progress.value = null;
  }

  Future<void> _scanOnce() async {
    if (!await requestAccess()) {
      if (count == 0) status = LibraryStatus.needsPermission;
      return _notify();
    }
    final files = await listSystemMusic();
    if (_closed) return;
    if (files == null && roots.isEmpty && count == 0) {
      status = LibraryStatus.needsFolder;
      return _notify();
    }
    status = LibraryStatus.ready;
    progress.value = (done: 0, total: 0);
    _notify();

    // Con la biblioteca vacía, las canciones aparecen según se leen. Con algo ya en pantalla
    // se espera al final, para que la lista no se mueva bajo el dedo.
    final live = count == 0;
    final sinceRefresh = Stopwatch()..start();
    await for (final event in library.scan(files: files)) {
      if (_closed) return;
      if (event.summary case final summary?) {
        final changed =
            summary.added + summary.updated + summary.moved + summary.missing;
        // Las que vuelven no cuentan como cambio, pero hay más que antes.
        if (changed > 0 ||
            live ||
            await library.count(filter: allTracks) != count) {
          await _refresh();
        }
        // Al quitar la última carpeta se vuelve a la pantalla de elegir una.
        if (files == null && roots.isEmpty && count == 0) {
          status = LibraryStatus.needsFolder;
          _notify();
        }
      } else {
        progress.value = (done: event.done, total: event.total);
        if (live && sinceRefresh.elapsedMilliseconds > 1000) {
          await _refresh();
          sinceRefresh.reset();
        }
      }
    }
  }

  Future<void> addFolder(String path) async {
    await library.addRoot(path: path);
    await _refresh();
    await rescan();
  }

  Future<void> removeFolder(String path) async {
    await library.removeRoot(path: path);
    await _refresh();
    await rescan();
  }

  /// Deja de enseñar una carpeta y lo que tenga dentro. Devuelve sus canciones.
  Future<Set<int>> hideFolder(String path) async {
    final gone = await library.hideFolder(path: path);
    await _refresh();
    return {...gone.inner};
  }

  Future<void> showFolder(String path) async {
    await library.showFolder(path: path);
    await _refresh();
    await rescan();
  }

  // ── Favoritas y listas ─────────────────────────────────────────────

  /// Lo cambiado en esta sesión: las canciones ya leídas no se modifican.
  final Map<int, bool> _liked = {};

  bool isLiked(Track track) => _liked[track.id] ?? track.liked;

  Future<void> toggleLike(Track track) async {
    final liked = !isLiked(track);
    _liked[track.id] = liked;
    await library.setLiked(id: track.id, liked: liked);
    changed();
  }

  /// Avisa de un cambio hecho en [library], para que las listas se vuelvan a pedir.
  void changed() {
    revision++;
    _notify();
  }

  /// Vuelve a mirar cuántas hay.
  Future<void> refresh() => _refresh();

  Future<void> _refresh() async {
    count = await library.count(filter: allTracks);
    roots = await library.roots();
    hidden = await library.hidden();
    if (count > 0) status = LibraryStatus.ready;
    revision++;
    _notify();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    library.stopScan();
    progress.dispose();
    super.dispose();
  }
}

/// Canciones de un filtro, traídas de la base de datos por páginas según se ven.
class TrackPages extends ChangeNotifier {
  TrackPages(this.library, this.filter, this.sort) {
    unawaited(_open());
  }

  static const pageSize = 200;

  final Library library;
  final Filter filter;
  final Sort sort;

  /// `null` hasta que se sabe.
  int? count;
  final Map<int, List<Track>> _pages = {};
  final Set<int> _asked = {};
  bool _closed = false;

  /// `null` si aún no ha llegado; la pide.
  Track? operator [](int index) {
    final page = index ~/ pageSize;
    if (_pages[page] case final tracks?) {
      return tracks.elementAtOrNull(index % pageSize);
    }
    if (_asked.add(page)) unawaited(_load(page));
    return null;
  }

  Future<List<Track>> all() =>
      library.tracks(filter: filter, sort: sort, offset: 0, limit: count ?? 0);

  Future<void> _open() async {
    _asked.add(0);
    await _load(0);
    final n = await library.count(filter: filter);
    if (_closed) return;
    count = n;
    notifyListeners();
  }

  Future<void> _load(int page) async {
    final tracks = await library.tracks(
      filter: filter,
      sort: sort,
      offset: page * pageSize,
      limit: pageSize,
    );
    if (_closed) return;
    _pages[page] = tracks;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
