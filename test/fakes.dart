import 'dart:async';

import 'package:flutter/foundation.dart' hide Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:reproductor/app/theme_files.dart';
import 'package:reproductor/player/audio_engine.dart';
import 'package:reproductor/src/rust/api/library.dart';

Track track(int id, {int ms = 100000, String? title, String artist = ''}) =>
    Track(
      id: id,
      path: '/m/$id.mp3',
      title: title ?? 'T$id',
      artist: artist,
      album: '',
      albumArtist: '',
      genre: '',
      durationMs: ms,
      liked: false,
    );

/// La carpeta de temas, en un sitio de prueba.
class FakeThemeFiles extends ThemeFiles {
  FakeThemeFiles(this.folder);

  final String folder;
  bool chosen = true;

  @override
  Future<bool> hasFolder() async => chosen;
  @override
  Future<void> leaveFolder() async => chosen = false;
  @override
  Future<String> defaultFolder() async => folder;
}

/// Un motor sin sonido que pasa de canción como el de verdad.
class FakeEngine implements AudioEngine {
  EngineItem? now;
  EngineItem? after;
  EngineItem? before;
  Duration start = Duration.zero;
  final List<String> opened = [];

  /// Para comprobar que las órdenes no se pisan.
  Duration delay = Duration.zero;

  /// Si avisa de la posición nada más saltar; el de verdad tarda un poco.
  bool answers = true;

  /// Títulos que no se pueden abrir.
  Set<String> broken = {};

  @override
  final ValueNotifier<bool> playing = ValueNotifier(false);
  @override
  final ValueNotifier<int?> current = ValueNotifier(null);
  @override
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);
  final positions = StreamController<Duration>.broadcast(sync: true);
  final fails = StreamController<int>.broadcast();
  final commands = StreamController<SystemSkip>.broadcast(sync: true);
  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<int> get errors => fails.stream;
  @override
  Stream<SystemSkip> get skips => commands.stream;

  @override
  Future<void> open(
    EngineItem item, {
    bool play = true,
    Duration start = Duration.zero,
  }) async {
    await Future<void>.delayed(delay);
    opened.add(item.title);
    now = item;
    before = after = null;
    this.start = start;
    current.value = item.key;
    playing.value = play;
    if (broken.contains(item.title)) fails.add(item.key);
  }

  /// Como el de verdad: cerrado, no admite más órdenes.
  bool closed = false;

  @override
  Future<void> setVolume(double level) async {}

  double speed = 1;
  @override
  Future<void> setSpeed(double speed) async => this.speed = speed;

  @override
  Future<void> setNeighbors(EngineItem? previous, EngineItem? next) async {
    await Future<void>.delayed(delay);
    if (closed) throw StateError('cerrado');
    before = previous;
    after = next;
  }

  /// La canción termina sola.
  void finish() {
    now = after ?? now;
    if (after == null) {
      playing.value = false;
    } else {
      current.value = now!.key;
    }
  }

  @override
  Future<void> play() async => playing.value = true;
  @override
  Future<void> pause() async => playing.value = false;
  @override
  Future<void> seek(Duration position) async {
    if (answers) positions.add(position);
  }

  @override
  Future<void> dispose() async {}
}

class FakeLibrary extends Fake implements Library {
  final List<int> plays = [];

  /// Lo último escuchado en cada lista.
  final Map<String, int> heard = {};
  @override
  Future<bool> heardInList({required String list, required int track}) async {
    if (heard[list] == track) return false;
    heard[list] = track;
    return true;
  }

  Session? stored;
  Set<int> gone = {};

  @override
  Future<void> addPlay({required int id, required int atMs}) async =>
      plays.add(id);
  @override
  Future<void> saveSession({required Session session}) async =>
      stored = session;
  @override
  Future<void> savePosition({required int at, required int positionMs}) async {
    if (stored case final s?) {
      stored = Session(
        queue: s.queue,
        unshuffled: s.unshuffled,
        at: at,
        positionMs: positionMs,
        repeat: s.repeat,
        list: s.list,
      );
    }
  }

  /// Letra de cada canción y lo que tarda en llegar.
  final Map<int, Lyrics> words = {};
  final Map<int, Duration> slow = {};
  final Map<int, int> delays = {};

  @override
  Future<Lyrics?> lyrics({
    required int id,
    required String path,
    Uint8List? given,
  }) async {
    await Future<void>.delayed(slow[id] ?? Duration.zero);
    return words[id];
  }

  /// Lo guardado de Internet: el texto y cuándo volver a buscar.
  final Map<int, (String?, int)> fromWeb = {};
  @override
  Future<bool> onlineLyricsDue({required int id, required int nowMs}) async =>
      (fromWeb[id]?.$2 ?? 0) <= nowMs;
  @override
  Future<void> setOnlineLyrics({
    required int id,
    String? text,
    required int againMs,
  }) async {
    fromWeb[id] = (text, againMs);
    if (text != null) {
      words[id] = Lyrics(
        synced: true,
        lines: const [],
        online: true,
        own: false,
      );
    }
  }

  @override
  Future<int> lyricsDelay({required int id}) async => delays[id] ?? 0;
  @override
  Future<void> setLyricsDelay({required int id, required int ms}) async =>
      delays[id] = ms;
  @override
  Future<void> setSetting({required String key, required String value}) async {}

  @override
  Future<Session?> session() async => stored;
  @override
  Future<List<Track>> tracksById({required Int64List ids}) async => [
    for (final id in ids.inner)
      if (!gone.contains(id)) track(id),
  ];
}
