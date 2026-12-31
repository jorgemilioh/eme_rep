import 'dart:math';

import '../src/rust/api/library.dart';

enum Repeat { off, all, one }

/// Un puesto en la cola. La misma canción puede estar varias veces, cada una en el suyo.
class Entry {
  Entry(this.track);

  /// Cambia si se corrigen sus datos.
  Track track;
}

/// La cola en el orden en que suena. No sabe nada del sonido.
class PlayQueue {
  List<Entry> _entries = [];

  /// El orden sin mezclar, solo en aleatorio.
  List<Entry>? _natural;

  int at = 0;
  Repeat repeat = Repeat.off;

  int get length => _entries.length;
  Entry operator [](int i) => _entries[i];
  Entry? get current => _entries.elementAtOrNull(at);
  bool get shuffled => _natural != null;
  List<Entry> get entries => List.unmodifiable(_entries);
  List<Entry> get natural => List.unmodifiable(_natural ?? const <Entry>[]);

  int indexOf(Entry entry) => _entries.indexWhere((e) => identical(e, entry));

  /// Sustituye la cola. En aleatorio, la elegida va primero y el resto se mezcla.
  void set(List<Track> tracks, int index) {
    final mix = shuffled;
    _entries = [for (final t in tracks) Entry(t)];
    _natural = null;
    at = index;
    if (mix) shuffle();
  }

  void restore(List<Entry> entries, List<Entry>? natural, int index) {
    _entries = [...entries];
    _natural = natural == null ? null : [...natural];
    at = index;
  }

  void shuffle([Random? random]) {
    if (shuffled || _entries.isEmpty) return;
    _natural = [..._entries];
    final first = _entries.removeAt(at);
    _entries
      ..shuffle(random)
      ..insert(0, first);
    at = 0;
  }

  /// Vuelve al orden original sin cambiar lo que suena.
  void unshuffle() {
    final natural = _natural;
    if (natural == null) return;
    final now = current;
    _entries = natural;
    _natural = null;
    at = now == null ? 0 : max(0, indexOf(now));
  }

  /// La siguiente, o `null` si se acaba. Repetir una solo cuenta si la canción termina sola.
  int? after({required bool ended}) {
    if (_entries.isEmpty) return null;
    if (ended && repeat == Repeat.one) return at;
    if (at + 1 < length) return at + 1;
    return repeat == Repeat.off ? null : 0;
  }

  int? before() {
    if (at > 0) return at - 1;
    return repeat == Repeat.off || _entries.isEmpty ? null : length - 1;
  }

  void playNext(List<Track> tracks) => _insert(tracks, afterCurrent: true);
  void add(List<Track> tracks) => _insert(tracks, afterCurrent: false);

  void _insert(List<Track> tracks, {required bool afterCurrent}) {
    final fresh = [for (final t in tracks) Entry(t)];
    final now = current;
    for (final list in [_entries, ?_natural]) {
      final i = afterCurrent && now != null
          ? list.indexWhere((e) => identical(e, now)) + 1
          : list.length;
      list.insertAll(i, fresh);
    }
  }

  /// Quita un puesto. Si era el que sonaba, [at] queda en el siguiente.
  void removeAt(int i) {
    final gone = _entries.removeAt(i);
    _natural?.removeWhere((e) => identical(e, gone));
    if (i < at) at--;
    if (at >= length) at = max(0, length - 1);
  }

  /// Quita los que cumplan [test], menos el actual.
  void removeOthers(bool Function(Entry) test) {
    final now = current;
    bool gone(Entry e) => !identical(e, now) && test(e);
    _entries.removeWhere(gone);
    _natural?.removeWhere(gone);
    if (now != null) at = indexOf(now);
  }

  /// Lleva un puesto a la posición [to], contada sin él.
  void move(int from, int to) {
    final now = current;
    _entries.insert(to, _entries.removeAt(from));
    if (now != null) at = indexOf(now);
  }

  void clear() {
    _entries = [];
    _natural = null;
    at = 0;
  }
}
