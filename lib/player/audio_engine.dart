import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

/// Una canción tal como la necesita el motor.
@immutable
class EngineItem {
  const EngineItem({
    required this.key,
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.cover,
  });

  /// Identifica esta puesta en marcha, no la canción: la misma puede ir dos veces seguidas.
  final int key;
  final String path;
  final String title;
  final String artist;
  final String album;

  /// Ruta de la carátula en el disco.
  final String? cover;
}

/// Botones de la notificación, los auriculares o el teclado.
enum SystemSkip { next, previous }

/// Lo único que la interfaz sabe del sonido: permite cambiar de biblioteca sin tocarla.
///
/// Solo conoce la canción que suena y sus vecinas; la cola la lleva la app. Así cuesta lo mismo
/// con diez canciones que con diez mil.
abstract interface class AudioEngine {
  ValueListenable<bool> get playing;

  /// `key` de lo que suena, o `null` si no hay nada.
  ValueListenable<int?> get current;
  ValueListenable<Duration> get duration;
  Stream<Duration> get position;

  /// `key` de lo que no se pudo reproducir.
  Stream<int> get errors;
  Stream<SystemSkip> get skips;

  Future<void> open(
    EngineItem item, {
    bool play = true,
    Duration start = Duration.zero,
  });

  /// Lo que va antes y después de lo que suena. La siguiente entra sin hueco.
  Future<void> setNeighbors(EngineItem? previous, EngineItem? next);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// De 0 a 1.
  Future<void> setVolume(double level);

  /// 1 es la normal. El tono no cambia, y vale también para las que vengan después.
  Future<void> setSpeed(double speed);
  Future<void> dispose();
}

class MpvEngine implements AudioEngine {
  /// Arranca cuando acabe [after], o ya. Mientras tanto, lo que se le pida espera.
  MpvEngine({Future<void>? after}) {
    _ready = _start(after);
    // Si no puede arrancar, falla lo que se le pida, no la app entera.
    _ready.ignore();
  }

  static Future<MpvEngine> start() async {
    final engine = MpvEngine();
    await engine._ready;
    return engine;
  }

  late final Future<Player> _ready;

  Future<Player> _start(Future<void>? after) async {
    await after;
    MpvAudioKit.ensureInitialized();
    player = Player();
    // Solo audio, y solo del disco: un archivo puede llamarse .mp3 y ser por dentro una lista que
    // haría conectarse a donde diga quien la hizo.
    for (final (name, value) in const [
      ('demuxer', 'lavf'),
      ('demuxer-lavf-o', 'protocol_whitelist=[file]'),
      ('access-references', 'no'),
    ]) {
      await player.setRawProperty(name, value);
    }
    // Notificación, pantalla de bloqueo y teclas multimedia; en Android, además, segundo plano.
    // Saltar de canción lo decide la app, que es quien tiene la cola.
    await player.setMediaSession(
      const MediaSession(autoApplyPlaylistNavigation: false),
    );
    _subs = [
      player.stream.playWhenReady.listen((v) => playing.value = v),
      player.stream.duration.listen((v) => duration.value = v),
      player.stream.playlist.listen((p) => current.value = _key(p.current)),
    ];
    return player;
  }

  @visibleForTesting
  late final Player player;
  List<StreamSubscription<void>> _subs = const [];

  /// Los avisos del motor, desde que lo haya.
  Stream<T> _from<T>(Stream<T> Function(PlayerStream stream) of) =>
      Stream.fromFuture(_ready).asyncExpand((player) => of(player.stream));

  @override
  final ValueNotifier<bool> playing = ValueNotifier(false);
  @override
  final ValueNotifier<int?> current = ValueNotifier(null);
  @override
  final ValueNotifier<Duration> duration = ValueNotifier(Duration.zero);
  @override
  Stream<Duration> get position => _from((stream) => stream.position);
  @override
  Stream<int> get errors =>
      _from((stream) => stream.endFile)
          .where((e) => e.reason == MpvEndFileReason.error)
          .map((e) => _key(e.media))
          .where((key) => key != null)
          .cast<int>();
  @override
  Stream<SystemSkip> get skips =>
      _from((stream) => stream.mediaSessionCommands)
          .map(
            (c) => switch (c) {
              MediaSessionCommandNext() => SystemSkip.next,
              MediaSessionCommandPrevious() => SystemSkip.previous,
              _ => null,
            },
          )
          .where((s) => s != null)
          .cast<SystemSkip>();

  static int? _key(Media? media) => switch (media?.extras?['key']) {
    final int key => key,
    _ => null,
  };

  @override
  Future<void> open(
    EngineItem item, {
    bool play = true,
    Duration start = Duration.zero,
  }) async => (await _ready).open(_media(item, start), play: play);

  @override
  Future<void> setNeighbors(EngineItem? previous, EngineItem? next) async {
    final player = await _ready;
    await player.clearPlaylist(keepCurrent: true);
    // La siguiente primero: es la que no puede llegar tarde.
    if (next != null) await player.add(_media(next));
    if (previous != null) await player.insert(0, _media(previous));
  }

  static Media _media(EngineItem i, [Duration start = Duration.zero]) => Media(
    Uri.file(i.path).toString(),
    start: start == Duration.zero ? null : start,
    extras: {
      'key': i.key,
      'title': i.title,
      'artist': i.artist,
      'album': i.album,
      if (i.cover case final cover?) 'art': Uri.file(cover).toString(),
    },
  );

  @override
  Future<void> play() async => (await _ready).play();
  @override
  Future<void> pause() async => (await _ready).pause();
  @override
  Future<void> seek(Duration position) async =>
      (await _ready).seek(position, exact: true);

  @override
  Future<void> setVolume(double level) async =>
      (await _ready).setVolume(level * 100);

  @override
  Future<void> setSpeed(double speed) async => (await _ready).setRate(speed);

  @override
  Future<void> dispose() async {
    final player = await _ready;
    for (final s in _subs) {
      await s.cancel();
    }
    await player.dispose();
    playing.dispose();
    current.dispose();
    duration.dispose();
  }
}
