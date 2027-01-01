import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/painting.dart' show HSLColor;
import 'package:flutter_test/flutter_test.dart';
import 'package:reproductor/app/settings.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/player/skins/player_skin.dart';
import 'package:reproductor/theme/app_theme.dart';
import 'package:reproductor/theme/theme_model.dart';
import 'package:reproductor/theme/tones.dart';

import 'fakes.dart';

void main() {
  late Directory temp;
  late FakeThemeFiles files;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('temas');
    files = FakeThemeFiles('${temp.path}/Temas');
  });
  tearDown(() async {
    AppTheme.current = AppTheme.night;
    await temp.delete(recursive: true);
  });

  File at(String name) => File('${files.folder}/$name');
  List<String> saved() => [
    for (final f in Directory(files.folder).listSync()) f.uri.pathSegments.last,
  ]..sort();

  test('un tema exportado vuelve igual', () {
    for (final t in AppTheme.included) {
      expect(AppTheme.parse(jsonEncode(t)), t);
    }
    final own = AppTheme.night.copyWith(
      name: 'Ñandú «1»',
      accent: () => const Color(0xFF123456),
      line: () => const Color(0xFF654321),
      dyed: const {Dye.card, Dye.line},
      speed: 1.35,
      bounce: .25,
    );
    expect(AppTheme.parse(jsonEncode(own)), own);
  });

  test('un archivo ajeno se rechaza, y uno roto se arregla', () {
    for (final text in ['', 'hola', '[]', '3', 'null', '{"nombre":"x"}']) {
      expect(AppTheme.parse(text), isNull, reason: text);
    }
    final odd = AppTheme.parse(
      '{"formato":"reproductor-tema","nombre":7,"fondo":"rojo","acento":12,'
      '"redondeo":99,"velocidad":-4,"rebote":"mucho","letra":"comic",'
      '"densidad":null,"tinte":"no"}',
    )!;
    expect(odd.background, AppTheme.night.background);
    expect(odd.accent, isNull);
    expect(odd.roundness, AppTheme.maxRoundness);
    expect(odd.speed, AppTheme.minSpeed);
    expect(odd.bounce, 0);
    expect(odd.font, AppFont.system);
    expect(odd.name, '');
    final long = jsonEncode(AppTheme.night.copyWith(name: 'a' * 500));
    expect(AppTheme.parse(long)!.name.length, AppTheme.nameLimit);
  });

  test('se lee con cualquier fondo, acento y carátula', () {
    const steps = [0, 64, 128, 192, 255];
    final colors = [
      for (final r in steps)
        for (final g in steps)
          for (final b in steps) (r << 16) | (g << 8) | b,
      0x777777,
      0x757575,
    ];
    final bad = <String>[];
    void check(String what, Color a, Color b, double least) {
      final c = Tones.contrast(a, b);
      if (c < least) {
        bad.add(
          '$what ${AppTheme.hex(a)}/${AppTheme.hex(b)} '
          '${c.toStringAsFixed(2)}',
        );
      }
    }

    for (final bg in colors) {
      final base = AppTheme.night.copyWith(background: Color(0xFF000000 | bg));
      AppTheme.current = base;
      check('texto', Tones.text, Tones.background, 4.5);
      check('texto en tarjeta', Tones.text, Tones.surface, 4.5);
      check('secundario', Tones.muted, Tones.background, 4.5);
      check('secundario en tarjeta', Tones.muted, Tones.surface, 4.5);
      for (final cover in colors) {
        AppTheme.current = base;
        final deep = Tones.deep(cover);
        check('texto en carátula', Tones.text, deep, 4.5);
        check('secundario en carátula', Tones.mutedOn(deep), deep, 4.5);
        check('acento', Tones.accent(cover), Tones.background, 3);
        check('acento en carátula', Tones.accent(cover), deep, 3);
        AppTheme.current = base.copyWith(
          accent: () => Color(0xFF000000 | cover),
        );
        check('acento fijo', Tones.accent(null), Tones.background, 3);
      }
    }
    expect(bad.length, 0, reason: '${bad.length}: ${bad.take(12).join('\n')}');
  });

  test('se lee también con los colores que se elijan', () {
    const picks = [0x000000, 0xFFFFFF, 0x808080, 0xFFC91F, 0x1F1FD6, 0xC0392B];
    final colors = [for (final p in picks) Color(0xFF000000 | p)];
    final bad = <String>[];
    void check(String what, Color a, Color b, double least) {
      if (Tones.contrast(a, b) < least) {
        bad.add(
          "$what ${AppTheme.hex(a)}/${AppTheme.hex(b)} ${jsonEncode(AppTheme.current)}",
        );
      }
    }

    void all(AppTheme theme) {
      AppTheme.current = theme;
      final under = [
        Tones.background,
        Tones.surface,
        if (theme.fill == Fill.gradient) Tones.second,
        // El peor punto posible de una imagen, con el fondo por encima.
        if (theme.fill == Fill.image)
          for (final p in [colors[0], colors[1]])
            Color.lerp(p, Tones.background, Tones.cloak)!,
      ];
      for (final u in under) {
        check('texto', Tones.text, u, 4.5);
        check('secundario', Tones.muted, u, 4.5);
        check('título', Tones.titles, u, 3);
        check('acento', Tones.accent(0x804020), u, 3);
      }
      final card = Tones.mini(0x804020);
      final mini = theme.mini == null
          ? Shade.song(0x804020, on: card)
          : Shade.block(card);
      final panel = theme.panel == null
          ? Shade.song(0x804020)
          : Shade.block(theme.panel!);
      for (final s in [mini, panel]) {
        check('texto en tarjeta', s.text, s.ground, 4.5);
        check('secundario en tarjeta', s.muted, s.ground, 4.5);
        check('acento en tarjeta', s.accent, s.ground, 3);
        check('dentro del botón', s.onAccent, s.accent, 4.5);
      }
      check('título en grande', Tones.titlesOn(panel.ground), panel.ground, 3);
    }

    // Con cada parte sacada de la carátula, y con todas.
    for (final theme in AppTheme.included) {
      for (final cover in [...picks, 0x804020, 0x0A0A0A, 0xF4F4F4]) {
        for (final dyed in [
          for (final d in Dye.values) {d},
          {...Dye.values},
        ]) {
          for (final fill in [Fill.plain, Fill.gradient]) {
            all(dressed(theme.copyWith(dyed: dyed, fill: fill), cover));
          }
        }
      }
    }
    for (final theme in AppTheme.included) {
      all(theme);
      all(theme.copyWith(fill: Fill.gradient));
      all(theme.copyWith(fill: Fill.image, image: () => 'a', fillSeen: 1));
    }
    for (final a in colors) {
      for (final b in colors) {
        for (final c in colors) {
          for (final fill in [Fill.plain, Fill.gradient, Fill.image]) {
            all(
              AppTheme(
                name: '',
                background: a,
                ink: b,
                card: c,
                titles: b,
                accent: c,
                mini: b,
                panel: c,
                second: b,
                fill: fill,
                image: 'a',
                fillSeen: 1,
              ),
            );
          }
        }
      }
    }
    expect(bad.length, 0, reason: '${bad.length}: ${bad.take(12).join('\n')}');
  });

  test('los colores de la carátula no cambian el tema guardado', () async {
    final settings = Settings(FakeLibrary(), {});
    final themes = ThemeModel(settings, files);
    var painted = 0;
    themes.addListener(() => painted++);
    // Sin colores de la carátula, cambiar de canción no repinta la app.
    themes.wear(0xC0392B);
    expect(painted, 0);

    final mine = AppTheme.night.copyWith(
      name: 'Mío',
      border: 2,
      dyed: {Dye.background, Dye.line},
    );
    await themes.use(mine);
    final red = AppTheme.current;
    expect(themes.theme, mine);
    expect(red.background, isNot(mine.background));
    expect(Tones.line, red.line);
    expect(HSLColor.fromColor(red.background).lightness, lessThan(.31));
    painted = 0;
    themes.wear(0x1F1FD6);
    expect(painted, 1);
    expect(AppTheme.current.background, isNot(red.background));
    // La misma carátula otra vez, tampoco.
    themes.wear(0x1F1FD6);
    expect(painted, 1);
    // Sin carátula, los del tema.
    themes.wear(null);
    expect(Tones.background, mine.background);
    expect(Tones.line, Tones.text);
    // La tarjeta de los mandos no aparece y desaparece.
    final panel = mine.copyWith(dyed: {Dye.panel});
    expect(dressed(panel, null).panel, isNotNull);
    expect(dressed(panel, 0x1F1FD6).panel, isNotNull);
    // De día sigue siendo claro.
    final day = AppTheme.night.copyWith(
      background: const Color(0xFFFFFFFF),
      dyed: {Dye.background},
    );
    final light = dressed(day, 0x0A0A3A).background;
    expect(HSLColor.fromColor(light).lightness, greaterThan(.83));
  });

  test('los archivos de antes siguen valiendo', () {
    final old = AppTheme.parse(
      '{"formato":"reproductor-tema","nombre":"Viejo","fondo":"#101840",'
      '"acento":"#4CC9F0","tinte":true,"caratulaDeFondo":0.5,"letra":"serif",'
      '"densidad":"compact","redondeo":1.2,"velocidad":1.5,"rebote":0.2}',
    )!;
    expect(
      old,
      const AppTheme(
        name: 'Viejo',
        background: Color(0xFF101840),
        accent: Color(0xFF4CC9F0),
        backdrop: .5,
        font: AppFont.serif,
        density: Density.compact,
        roundness: 1.2,
        speed: 1.5,
        bounce: .2,
      ),
    );
    // Una ruta donde va el nombre de una imagen no se admite.
    final odd = AppTheme.parse(
      '{"formato":"reproductor-tema","imagen":"../../otra","reproductor":3,'
      '"ocultos":["times","nada"],"borde":-1,"colorBorde":"azul",'
      '"deCaratula":["card",7,"nada"]}',
    )!;
    expect((odd.image, odd.player, odd.border), (null, null, 0));
    expect(odd.hidden, {Part.times});
    expect((odd.line, odd.dyed.single), (null, Dye.card));
    expect(old.dyed, isEmpty);
  });

  test('la imagen de fondo se queda en el dispositivo', () async {
    final settings = Settings(FakeLibrary(), {});
    final themes = ThemeModel(settings, files);
    themes.show(
      AppTheme.night.copyWith(fill: Fill.image, image: () => 'abc123'),
    );
    await themes.save('Playa');
    expect(await at('Playa.tema').readAsString(), isNot(contains('abc123')));
    // Leer la carpeta no se la quita, ni aunque el archivo cambie.
    await themes.sync();
    expect(themes.own.single.image, 'abc123');
    expect(themes.saved, isTrue);
    await at('Playa.tema').writeAsString(
      jsonEncode(themes.own.single.portable.copyWith(name: 'Playa', speed: 2)),
    );
    await themes.sync();
    expect((themes.own.single.image, themes.own.single.speed), ('abc123', 2));
    expect(ThemeModel(settings, files).own.single.image, 'abc123');
  });

  test('un tema para el día y otro para la noche', () async {
    final settings = Settings(FakeLibrary(), {});
    AppTheme named(String name) =>
        AppTheme.included.firstWhere((t) => t.name == name);
    final themes = ThemeModel(settings, files);
    await themes.pick(named('Eme'));
    // El puesto es oscuro: se queda para la noche, y ahora es de día.
    await themes.setAuto(true);
    expect(themes.theme.name, 'Día');
    await themes.follow(dark: true);
    expect(themes.theme.name, 'Eme');
    // Lo que se elige es para el momento en que se está.
    await themes.pick(named('Teatro'));
    await themes.setSlot(named('Chicle'), dark: false);
    expect(themes.theme.name, 'Teatro');
    await themes.follow(dark: false);
    expect(themes.theme.name, 'Chicle');
    expect(themes.canUndo, isFalse);
    final later = ThemeModel(settings, files, dark: true);
    expect(later.theme.name, 'Teatro');
    await later.follow(dark: false);
    await themes.setAuto(false);
    await themes.follow(dark: true);
    expect(themes.theme.name, 'Chicle');
  });

  test('cada tema trae su reproductor, si no se ha fijado uno', () async {
    final settings = Settings(FakeLibrary(), {'reproductor': 'vinilo'});
    final themes = ThemeModel(settings, files);
    String now() => PlayerSkin.of(settings).id;
    AppTheme named(String name) =>
        AppTheme.included.firstWhere((t) => t.name == name);
    // Los de siempre respetan el que ya se usaba.
    expect(now(), 'vinilo');
    await themes.pick(named('Eme'));
    expect(now(), 'minimo');
    await PlayerSkin.named('radio')!.choose(settings);
    expect(now(), 'radio');
    await themes.pick(named('Chicle'));
    expect(now(), 'cd');
    await PlayerSkin.named('poster')!.choose(settings, pin: true);
    await themes.pick(named('Casete'));
    expect(now(), 'poster');
    for (final t in AppTheme.included) {
      expect(t.player == null, PlayerSkin.named(t.player) == null);
    }
  });

  test('se guarda, se deshace y se recuerda', () async {
    final settings = Settings(FakeLibrary(), {});
    final themes = ThemeModel(settings, files);
    expect(themes.theme, AppTheme.night);
    expect(themes.canUndo, isFalse);

    // Arrastrar solo enseña; soltar guarda, y es un solo paso.
    for (var i = 1; i <= 5; i++) {
      themes.show(themes.theme.copyWith(roundness: i / 5));
    }
    themes.show(themes.theme.copyWith(roundness: .5));
    expect(ThemeModel(settings, files).theme, AppTheme.night);
    themes.show(AppTheme.night.copyWith(roundness: .5));
    await themes.use(themes.theme);
    expect(themes.saved, isFalse);
    await themes.save('Mío');
    expect(themes.saved, isTrue);
    expect(themes.own.single.name, 'Mío');

    final later = ThemeModel(settings, files);
    expect(later.theme, themes.theme);
    expect(later.own, themes.own);

    // Volver a mano a uno conocido lo reconoce.
    await later.use(later.theme.copyWith(roundness: 1));
    expect(later.theme.name, 'Noche');
    await later.undo();
    expect(later.theme.name, 'Mío');
    expect(later.canUndo, isFalse);

    await later.remove(later.theme);
    expect(ThemeModel(settings, files).own, isEmpty);
    expect(later.theme.roundness, .5);
  });

  test('importar no pisa los que hay', () async {
    final themes = ThemeModel(Settings(FakeLibrary(), {}), files);
    Future<List<String>> give(AppTheme t) => themes.import([jsonEncode(t)]);
    expect(await give(AppTheme.included[1]), ['Día']);
    expect(themes.own, isEmpty);
    final other = AppTheme.night.copyWith(name: 'Día', roundness: .2);
    expect(await give(other), ['Día 2']);
    expect(await give(other), ['Día 2']);
    expect(themes.own.length, 1);
    expect(themes.theme.name, 'Día 2');
    expect(await give(other.copyWith(speed: 2)), ['Importado']);
    expect(saved(), ['Día 2.tema', 'Importado.tema']);

    // Varios a la vez se añaden sin cambiar el puesto; lo que no vale se salta.
    final many = await themes.import([
      jsonEncode(other.copyWith(name: 'Uno', bounce: .1)),
      'hola',
      jsonEncode(other.copyWith(name: 'Dos', bounce: .2)),
    ]);
    expect(many, ['Uno', 'Dos']);
    expect(themes.theme.name, 'Importado');
    expect(await themes.import(['', 'x']), isEmpty);
  });

  test('la carpeta manda: lo que se añade, cambia o borra allí', () async {
    final settings = Settings(FakeLibrary(), {});
    final themes = ThemeModel(settings, files);
    await themes.sync();
    await themes.save('Uno');
    await themes.save('Dos');
    expect(saved(), ['Dos.tema', 'Uno.tema']);

    // Sobrescribir uno propio no crea otro archivo.
    themes.show(themes.theme.copyWith(speed: 2));
    await themes.save('Dos');
    expect(saved(), ['Dos.tema', 'Uno.tema']);
    expect(AppTheme.parse(await at('Dos.tema').readAsString())!.speed, 2);

    await at('Uno.tema').delete();
    await at('Nuevo.tema')
        .writeAsString(jsonEncode(AppTheme.night.copyWith(bounce: .5)));
    await at('roto.tema').writeAsString('nada');
    await at('nota.txt').writeAsString('mía');
    await themes.sync();
    // Sin nombre dentro, el del archivo.
    expect(themes.own.map((t) => t.name), ['Dos', 'Nuevo']);
    expect(ThemeModel(settings, files).own, themes.own);

    // Uno que se rompe no se pierde de la app.
    await at('Dos.tema').writeAsString('');
    await themes.sync();
    expect(themes.own.map((t) => t.name), ['Dos', 'Nuevo']);

    await themes.remove(themes.own.last);
    expect(saved(), ['Dos.tema', 'nota.txt', 'roto.tema']);

    // Si desaparece la carpeta entera, se rehace.
    await Directory(files.folder).delete(recursive: true);
    await themes.sync();
    expect(saved(), ['Dos.tema']);
  });

  test('un archivo de otro nunca se pisa', () async {
    await Directory(files.folder).create();
    await at('Mío.tema').writeAsString('de otro');
    final themes = ThemeModel(Settings(FakeLibrary(), {}), files);
    await themes.save('Mío');
    expect(await at('Mío.tema').readAsString(), 'de otro');
    expect(saved(), ['Mío 2.tema', 'Mío.tema']);
  });

  test('sin carpeta se guardan en la app, y luego pasan a ella', () async {
    final settings = Settings(FakeLibrary(), {});
    files.chosen = false;
    final themes = ThemeModel(settings, files);
    await themes.sync();
    await themes.save('Mío');
    expect(Directory(files.folder).existsSync(), isFalse);
    expect(ThemeModel(settings, files).own.single.name, 'Mío');
    files.chosen = true;
    await themes.sync();
    expect(saved(), ['Mío.tema']);
    // Otra vez no los repite.
    await themes.sync();
    expect(saved(), ['Mío.tema']);
    expect(themes.own.length, 1);
    // Al dejar de usarla siguen en la app, y allí también.
    await themes.leave();
    expect(themes.own.single.name, 'Mío');
    expect(ThemeModel(settings, files).own.single.name, 'Mío');
    await themes.remove(themes.own.single);
    expect(themes.own, isEmpty);
    expect(saved(), ['Mío.tema']);
    // Elegida otra vez, vuelven los que tenga.
    files.chosen = true;
    expect(await themes.moveTo(files.folder), isTrue);
    expect(themes.own.single.name, 'Mío');
  });

  test('cambiar de carpeta copia y no borra', () async {
    final settings = Settings(FakeLibrary(), {});
    final themes = ThemeModel(settings, files);
    await themes.save('Mío');
    final other = '${temp.path}/Otra';
    expect(await themes.moveTo(other), isTrue);
    expect(saved(), ['Mío.tema']);
    expect(File('$other/Mío.tema').existsSync(), isTrue);
    expect(ThemeModel(settings, files).ownFolder, isTrue);
    await themes.save('Dos');
    expect(saved(), ['Mío.tema']);

    // Donde no se puede escribir, nada cambia.
    await File('${temp.path}/archivo').writeAsString('');
    expect(await themes.moveTo('${temp.path}/archivo'), isFalse);
    expect(await themes.folder(), other);
    expect(themes.own.length, 2);

    // Volver no duplica el que ya estaba.
    expect(await themes.moveTo(null), isTrue);
    expect(themes.ownFolder, isFalse);
    expect(saved(), ['Dos.tema', 'Mío.tema']);
    expect(themes.own.length, 2);
  });

  test('cualquier nombre da un archivo válido', () async {
    final themes = ThemeModel(Settings(FakeLibrary(), {}), files);
    for (final name in ['a/b\\c:*?', 'CON', '...', '..', 'Ñandú «1»', '🎵']) {
      await themes.save(name);
    }
    expect(saved().length, 6);
    final names = {for (final t in themes.own) t.name};
    themes.own.clear();
    await themes.sync();
    expect({for (final t in themes.own) t.name}, names);
  });

  test('ajustes guardados estropeados no impiden abrir', () {
    final themes = ThemeModel(
      Settings(FakeLibrary(), {'tema': '{', 'temas': '{"a":1}'}),
      files,
    );
    expect(themes.theme, AppTheme.night);
    expect(themes.own, isEmpty);
  });

  test('las secciones se ordenan y se ocultan', () async {
    final settings = Settings(FakeLibrary(), {});
    expect(Section.barOf(settings), Section.bar);
    await Section.keep(settings, [Section.albums, Section.songs]);
    expect(Section.barOf(settings), [Section.albums, Section.songs]);
    for (final bad in ['', 'nada', 'search']) {
      expect(
        Section.barOf(Settings(FakeLibrary(), {'secciones': bad})),
        Section.bar,
      );
    }
  });
}
