import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../library/track_list.dart';

/// La copia de prueba, que se mide a sí misma: `--dart-define=PRUEBA=true`.
const trial = bool.fromEnvironment('PRUEBA');

/// Lo que tarda en abrir y cómo de fluida va.
class Measures {
  Measures._();

  static final now = Measures._();

  int? _songs;
  int _frames = 0;
  int _late = 0;

  static Future<void> take() async {
    final songs = songsShown();
    final age = await const MethodChannel('reproductor/medidas')
        .invokeMethod<int>('edad')
        .onError((_, _) => null);
    if (age == null) return;
    final opened = DateTime.now().subtract(Duration(milliseconds: age));
    now._songs = (await songs).difference(opened).inMilliseconds;
    // El arranque ya está medido: no cuenta para lo fluida que va.
    await Future<void>.delayed(const Duration(seconds: 3));
    WidgetsBinding.instance.addTimingsCallback(now._count);
  }

  void _count(List<FrameTiming> frames) {
    final rate = PlatformDispatcher.instance.displays.first.refreshRate;
    final most = 1000000 / (rate > 0 ? rate : 60);
    _frames += frames.length;
    _late += frames
        .where(
          (f) =>
              f.buildDuration.inMicroseconds > most ||
              f.rasterDuration.inMicroseconds > most,
        )
        .length;
  }

  String get text {
    final rate = PlatformDispatcher.instance.displays.first.refreshRate.round();
    String ms(int? v) => v == null ? 'sin medir' : '$v ms';
    final late = _frames == 0 ? 0 : _late * 100 / _frames;
    return 'Canciones a la vista: ${ms(_songs)}\n'
        'Imágenes con retraso: $_late de $_frames '
        '(${late.toStringAsFixed(1).replaceAll('.', ',')} %)\n'
        'Pantalla a $rate Hz\n'
        'Memoria: ${ProcessInfo.currentRss >> 20} MB';
  }
}

/// Cuándo acabó de pintarse la primera imagen con canciones. Hay que pedirlo antes de que salga.
Future<DateTime> songsShown() {
  final done = Completer<DateTime>();
  final binding = WidgetsBinding.instance;
  int? built;
  void look(Duration _) {
    if (firstRow() == null) return binding.addPostFrameCallback(look);
    built = Timeline.now;
  }

  void timed(List<FrameTiming> frames) {
    if (built case final built? when !done.isCompleted) {
      final frame = frames
          .where(
            (f) => f.timestampInMicroseconds(FramePhase.buildFinish) >= built,
          )
          .firstOrNull;
      if (frame == null) return;
      done.complete(
        DateTime.fromMicrosecondsSinceEpoch(
          frame.timestampInMicroseconds(FramePhase.rasterFinishWallTime),
        ),
      );
    }
  }

  binding
    ..addTimingsCallback(timed)
    ..addPostFrameCallback(look);
  return done.future.whenComplete(() => binding.removeTimingsCallback(timed));
}

/// La primera canción que haya en pantalla.
Element? firstRow() {
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    e.widget is TrackRow ? found = e : e.visitChildren(visit);
  }

  if (WidgetsBinding.instance.rootElement case final root?) visit(root);
  return found;
}
