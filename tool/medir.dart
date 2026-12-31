// Mide el arranque y el desplazamiento con una biblioteca grande. Deja el resultado en SALIDA.
// flutter build windows --release -t tool/medir.dart --dart-define=DATOS=<carpeta>
//   --dart-define=MUSICA=<carpeta con muchas canciones> --dart-define=SALIDA=<archivo>
// Al abrirlo mira además estas variables del entorno: CORTO (solo el arranque), TEMA y FONDO (con
// qué aspecto se desplaza), y REPRODUCTORES (lo que cuesta cada uno, sonando y en pausa).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:reproductor/app/scope.dart';
import 'package:reproductor/app/trial.dart';
import 'package:reproductor/main.dart' show launch;
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/player_sheet.dart';
import 'package:reproductor/player/skins/player_skin.dart';
import 'package:reproductor/src/rust/frb_generated.dart';
import 'package:reproductor/theme/app_theme.dart';

/// Fotogramas durante [action]: cuántos, y lo que tardó cada uno en ms.
Future<Map<String, Object>> frames(Future<void> Function() action) async {
  final seen = <FrameTiming>[];
  void add(List<FrameTiming> more) => seen.addAll(more);
  final binding = WidgetsBinding.instance..addTimingsCallback(add);
  await action();
  // Llegan por tandas.
  await Future<void>.delayed(const Duration(milliseconds: 1500));
  binding.removeTimingsCallback(add);
  Map<String, double> spread(Duration Function(FrameTiming) of) {
    final all = [for (final f in seen) of(f).inMicroseconds / 1000]..sort();
    double at(double p) =>
        all.isEmpty ? 0 : all[(p * (all.length - 1)).round()];
    return {'50%': at(.5), '90%': at(.9), '99%': at(.99), 'peor': at(1)};
  }

  return {
    'fotogramas': seen.length,
    'tarde': seen
        .where(
          (f) =>
              f.buildDuration.inMicroseconds > 16667 ||
              f.rasterDuration.inMicroseconds > 16667,
        )
        .length,
    'construir': spread((f) => f.buildDuration),
    'pintar': spread((f) => f.rasterDuration),
  };
}

/// Recorre la lista de canciones como con el dedo, y después de golpe.
Future<Map<String, Object>> scrolling() async {
  final list = Scrollable.of(firstRow()!).position;
  Future<void> run(double speed) => list.animateTo(
    (list.pixels + speed * 4).clamp(0, list.maxScrollExtent).toDouble(),
    duration: const Duration(seconds: 4),
    curve: Curves.linear,
  );
  return {
    'normal': await frames(() => run(2500)),
    'rapido': await frames(() => run(15000)),
    'muy rapido': await frames(() => run(80000)),
  };
}

/// Pone el aspecto con el que se va a medir.
Future<void> dress(String? name, String? fill) async {
  final Scope(:themes, :library) = Scope.of(firstRow()!);
  var theme = AppTheme.included.firstWhere(
    (t) => t.name == name,
    orElse: () => AppTheme.night,
  );
  if (fill != null) {
    final cover = await Directory(library.coversDir)
        .list()
        .firstWhere((f) => f.path.endsWith('_l.jpg'));
    final image = await library.library.storeWide(
      bytes: await File(cover.path).readAsBytes(),
    );
    theme = theme.copyWith(
      fill: Fill.values.byName(fill),
      fillSeen: 1,
      image: () => image,
    );
  }
  await themes.use(theme);
  await Future<void>.delayed(const Duration(seconds: 1));
}

/// Cada reproductor abierto: sonando solo se mueve lo suyo, y en pausa no se pinta nada.
Future<Map<String, Object>> skins() async {
  final row = firstRow()!;
  final Scope(:player, :settings) = Scope.of(row);
  PlayerSheetState? sheet;
  void visit(Element e) {
    if (e case StatefulElement(:final PlayerSheetState state)) sheet = state;
    e.visitChildren(visit);
  }

  // ignore: invalid_use_of_visible_for_testing_member
  await player.engine.setVolume(0);
  await player.play([(row.widget as TrackRow).track]);
  await player.cycleRepeat();
  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  sheet!.open();
  final all = <String, Object>{};
  for (final skin in PlayerSkin.all) {
    if (!player.playing) await player.toggle();
    await skin.choose(settings);
    await Future<void>.delayed(const Duration(seconds: 1));
    Future<void> wait() => Future<void>.delayed(const Duration(seconds: 2));
    all[skin.id] = await frames(wait);
    await player.toggle();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    all['${skin.id} en pausa'] = await frames(wait);
  }
  return all;
}

Future<void> main() async {
  final start = DateTime.now().microsecondsSinceEpoch;
  final marks = <String, double>{};
  final env = Platform.environment;
  void mark(String name) =>
      marks[name] = (DateTime.now().microsecondsSinceEpoch - start) / 1000;

  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  mark('rust');
  final model = await launch(
    env['DATOS'] ?? const String.fromEnvironment('DATOS'),
  );
  mark('app');
  final shown = songsShown();
  final first = <String>[];
  WidgetsBinding.instance.addTimingsCallback((all) {
    for (final f in all.take(max(0, 6 - first.length))) {
      first.add(
        '${f.buildDuration.inMilliseconds}+${f.rasterDuration.inMilliseconds}',
      );
    }
  });
  Map<String, Object>? list;
  if (model.count == 0) {
    final since = Stopwatch()..start();
    await model.addFolder(const String.fromEnvironment('MUSICA'));
    marks['escaneo'] = since.elapsedMicroseconds / 1000;
  } else {
    marks['canciones'] = ((await shown).microsecondsSinceEpoch - start) / 1000;
    // Lo que queda de arrancar: el motor de audio y mirar si hay música nueva.
    final after = await frames(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    list = {'arranque': after};
    if (env['TEMA'] ?? env['FONDO'] case _?) {
      await dress(env['TEMA'], env['FONDO']);
    }
    if (env.containsKey('REPRODUCTORES')) {
      list.addAll(await skins());
    } else if (!env.containsKey('CORTO')) {
      list.addAll(await scrolling());
    }
  }
  await File(env['SALIDA'] ?? const String.fromEnvironment('SALIDA'))
      .writeAsString(
        jsonEncode({
          'main': start,
          'primeros': first.join(' '),
          'marcas': marks,
          'canciones': model.count,
          'lista': ?list,
        }),
      );
  exit(0);
}
