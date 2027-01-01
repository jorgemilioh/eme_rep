// Lo que se personaliza: portadas de las listas, fondos, barras y la velocidad con el dedo.
// flutter test integration_test/aspecto_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:io';
import 'dart:ui';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/crisp_scroll.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/library/cover.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/now_playing.dart';
import 'package:reproductor/player/player_sheet.dart';
import 'package:reproductor/player/skins/player_skin.dart';
import 'package:reproductor/player/speed_controls.dart';
import 'package:reproductor/theme/app_theme.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('listas, fondos y velocidad', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    Future<void> rest([int tenths = 8]) async {
      for (var i = 0; i < tenths; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // ── Portadas de las listas ───────────────────────────────────────
    final rows = find.byType(TrackRow);
    final some = [
      for (var i = 0; i < 5; i++) tester.widget<TrackRow>(rows.at(i)).track,
    ];
    final mine = await w.library.createPlaylist(name: 'Viaje');
    await w.library.addToPlaylist(
      id: mine,
      tracks: Int64List.fromList([for (final t in some) t.id]),
    );
    for (final t in some) {
      await w.library.setLiked(id: t.id, liked: true);
    }
    w.model.changed();
    await rest();
    Future<String?> face(String list) async =>
        (await w.library.listFace(list: list)).cover;
    // Sin haberla escuchado, la primera que tenga.
    expect((await w.library.playlists()).single.cover, some.first.cover);

    await w.go(Section.lists);
    await rest();
    await w.shot('a-0-listas');
    await w.tapText('Viaje');
    await rest();
    await w.tap(find.text(some[3].title).last);
    await w.until(
      () => w.player.position.value > const Duration(milliseconds: 600),
      'que suene',
    );
    await rest();
    expect((await w.library.playlists()).single.cover, some[3].cover);
    // Las otras listas no cambian por eso.
    expect(await face('liked'), isNot(some[3].cover));
    await tester.binding.handlePopRoute();
    await rest();
    await w.shot('a-1-listas-oida');

    // Una fija, y otra vez la automática.
    await w.tapText('Favoritas');
    await rest();
    w.songs.image = await File('${w.model.coversDir}/${some[1].cover}_l.jpg')
        .readAsBytes();
    await w.tap(find.byTooltip('Más opciones').first);
    await rest();
    await w.tapText('Cambiar portada');
    await rest();
    expect((await w.library.listFace(list: 'liked')).fixed, isTrue);
    await w.shot('a-2-favoritas');
    await w.tap(find.byTooltip('Más opciones').first);
    await rest();
    await w.tapText('Volver a la portada automática');
    await rest();
    expect((await w.library.listFace(list: 'liked')).fixed, isFalse);
    await tester.binding.handlePopRoute();
    await rest();

    // ── Fondos, barras y formas ──────────────────────────────────────
    final image = await w.library.storeWide(bytes: w.songs.image!);
    expect(image, isNotNull);
    final wide = AppTheme.included[1];
    for (final (name, theme) in [
      ('degradado', AppTheme.night.copyWith(fill: Fill.gradient)),
      (
        'degradado-color',
        AppTheme.night.copyWith(
          fill: Fill.gradient,
          background: const Color(0xFF0A1A2F),
          second: () => const Color(0xFF5A1440),
          miniShape: BarShape.full,
          sectionShape: BarShape.full,
          names: BarNames.all,
        ),
      ),
      ('caratula', AppTheme.night.copyWith(fill: Fill.cover, fillSeen: 1)),
      ('caratula-dia', wide.copyWith(fill: Fill.cover, fillSeen: 1)),
      (
        'imagen',
        AppTheme.night.copyWith(
          fill: Fill.image,
          image: () => image,
          coverShape: CoverShape.circle,
          names: BarNames.none,
          sectionShape: BarShape.full,
          columns: 3,
        ),
      ),
      (
        'imagen-dia',
        wide.copyWith(
          fill: Fill.image,
          image: () => image,
          fillSeen: 1,
          border: 2,
          columns: 5,
          coverShape: CoverShape.square,
        ),
      ),
      // Si la copia ya no está, liso.
      (
        'sin-imagen',
        AppTheme.night.copyWith(fill: Fill.image, image: () => 'nada'),
      ),
    ]) {
      await w.size(390, 844);
      await w.themes.use(theme);
      await w.go(Section.songs);
      await rest();
      await tester.drag(find.byType(CrispScrollView), const Offset(0, -200));
      await rest();
      await w.shot('a-3-$name');
      await w.go(Section.albums);
      await rest();
      await w.shot('a-3-$name-albumes');
      await w.size(1280, 720);
      await rest();
      await w.shot('a-3-$name-pc');
    }
    await w.themes.pick(AppTheme.included.firstWhere((t) => t.name == 'Eme'));
    await rest();
    await w.shot('a-4-eme-pc');
    // Las letras que solo vienen en normal no se engruesan.
    await w.size(390, 844);
    for (final name in ['Recreativa', 'Teatro']) {
      await w.themes.pick(AppTheme.included.firstWhere((t) => t.name == name));
      await rest();
      await w.shot('a-4-$name');
    }
    await w.size(1280, 720);
    await w.themes.pick(AppTheme.included.firstWhere((t) => t.name == 'Eme'));
    await rest();

    // ── Velocidad, con el ratón en el panel ──────────────────────────
    // Lo que dice el motor, no la app.
    Future<double> sounding() async =>
        double.parse((await w.engine.player.getRawProperty('speed'))!);
    final cover =
        tester.getTopLeft(find.byType(NowPanel)) +
        const Offset(NowPanel.width / 2, 100);
    final press = await tester.startGesture(
      cover,
      kind: PointerDeviceKind.mouse,
    );
    await rest(5);
    expect(w.player.speed.value, 2);
    await w.shot('a-5-panel', still: true);
    await press.up();
    await rest();
    expect(w.player.speed.value, 1);
    // Mantener pulsado no lo amplía; un toque, sí.
    final sheet = tester.state<PlayerSheetState>(find.byType(PlayerSheet));
    expect(sheet.covering, isFalse);

    // ── Y con el dedo en todos los reproductores ─────────────────────
    await w.size(390, 844);
    await w.go(Section.songs);
    await rest();
    if (!w.player.playing) await w.player.toggle();
    await w.tap(find.byType(MiniPlayer));
    await rest();
    expect(sheet.covering, isTrue);
    for (final skin in PlayerSkin.all) {
      await w.player.seek(Duration.zero);
      await skin.choose(w.settings);
      await rest();
      final plan = skin.plan(const Size(390, 844), EdgeInsets.zero);
      final at = plan.hold.center;
      final g = await tester.startGesture(at);
      await rest(5);
      expect(w.player.speed.value, 2, reason: skin.id);
      expect(await sounding(), 2, reason: skin.id);
      await w.shot('a-6-${skin.id}', still: true);
      await g.moveBy(const Offset(-48, 0));
      await tester.pump();
      expect(w.player.speed.value, 1.5, reason: skin.id);
      // Pasarse no obliga a deshacer lo de más.
      await g.moveBy(const Offset(200, 0));
      await tester.pump();
      expect(w.player.speed.value, 3);
      await g.moveBy(const Offset(-24, 0));
      await tester.pump();
      expect(w.player.speed.value, 2.75);
      await g.up();
      await rest(3);
      expect(w.player.speed.value, 1, reason: skin.id);
      expect(await sounding(), 1);
      expect(sheet.covering, isTrue, reason: skin.id);
    }

    // De verdad va al doble: en un segundo de reloj, dos de canción.
    await PlayerSkin.all.first.choose(w.settings);
    await w.player.seek(Duration.zero);
    await rest();
    final g = await tester.startGesture(const Offset(150, 260));
    await rest(5);
    final from = w.player.now;
    final clock = Stopwatch()..start();
    await rest(20);
    final went = (w.player.now - from).inMilliseconds;
    expect(
      went / clock.elapsedMilliseconds,
      closeTo(2, .3),
      reason: '$went ms de canción en ${clock.elapsedMilliseconds}',
    );

    // Arriba, el candado: se queda al soltar y para la siguiente canción.
    await g.moveBy(const Offset(-48, 0));
    await tester.pump();
    await g.moveBy(const Offset(0, -80));
    await tester.pump();
    await rest(2);
    await w.shot('a-7-candado', still: true);
    await g.up();
    await rest();
    expect(w.player.keptSpeed.value, 1.5);
    final chip = find.descendant(
      of: find.byType(SpeedChip),
      matching: find.text('1,5×'),
    );
    expect(chip, findsOneWidget);
    await w.player.next();
    await rest();
    expect(await sounding(), 1.5);
    await w.shot('a-7-etiqueta');
    await w.tap(chip);
    await rest();
    expect(await sounding(), 1);
    expect(chip, findsNothing);

    // Si el sistema se lleva el dedo, no se queda acelerada.
    final lost = await tester.startGesture(const Offset(150, 260));
    await rest(5);
    expect(await sounding(), 2);
    await lost.cancel();
    await rest(3);
    expect(await sounding(), 1);

    // Sin gestos, desde el menú.
    await w.tap(find.byTooltip('Más opciones').last);
    await rest();
    await w.tapText('Velocidad');
    await rest();
    await w.shot('a-8-hoja');
    final slider = find.byType(Slider).last;
    await tester.tapAt(tester.getTopRight(slider) + const Offset(-30, 24));
    await rest();
    expect(w.player.keptSpeed.value, 3);
    await w.tapText('Velocidad normal');
    await rest();
    expect(await sounding(), 1);
    await tester.binding.handlePopRoute();
    await rest();

    // ── Los bordes caen en píxeles enteros, también a medio deslizar ──
    sheet.close();
    await rest();
    expect(sheet.covering, isFalse);
    await w.themes.use(AppTheme.night.copyWith(border: 2));
    for (final ratio in [2.0, 2.75, 3.0]) {
      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = const Size(360, 800) * ratio;
      for (final columns in [0, 2, 3, 5]) {
        await w.themes.use(
          AppTheme.night.copyWith(border: 2, columns: columns),
        );
        for (final section in [Section.songs, Section.albums, Section.lists]) {
          if (columns > 0 && section != Section.albums) continue;
          await w.go(section);
          await rest();
          final list = find.byType(CrispScrollView).hitTestable();
          final g = await tester.startGesture(tester.getCenter(list));
          for (final by in [0.0, -30.3, -41.7, -7.9]) {
            await g.moveBy(Offset(0, by));
            await tester.pump();
            final covers = find
                .descendant(of: list, matching: find.byType(Cover))
                .evaluate()
                .toList();
            expect(covers, isNotEmpty);
            for (final e in covers) {
              final box = e.renderObject! as RenderBox;
              final at = (box.localToGlobal(Offset.zero) & box.size);
              for (final edge in [at.left, at.top, at.right, at.bottom]) {
                expect(
                  (edge * ratio - (edge * ratio).round()).abs(),
                  lessThan(.02),
                  reason: '${section.name}, $columns columnas, a $ratio: $at',
                );
              }
            }
          }
          await g.up();
          await rest();
        }
      }
    }
    await w.size(390, 844);
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 300)));
}
