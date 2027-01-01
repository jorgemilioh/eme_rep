// El editor de temas: se ve al momento, se guarda, viaja en un archivo y cabe en todas partes.
// flutter test integration_test/temas_test.dart -d windows
//   --dart-define=MUSICA=<carpeta con álbumes> [--dart-define=CAPTURAS=<carpeta>]
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/about_page.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/app/settings_page.dart';
import 'package:reproductor/library/track_list.dart';
import 'package:reproductor/player/mini_player.dart';
import 'package:reproductor/player/player_sheet.dart';
import 'package:reproductor/player/skins/player_skin.dart';
import 'package:reproductor/theme/app_theme.dart';
import 'package:reproductor/theme/theme_editor.dart';

import '../tool/recorrido.dart';

void main() {
  prepare();

  testWidgets('ajustes y editor de temas a mano', (tester) async {
    final w = await Walk.start(tester);
    await w.size(390, 844);
    await w.show();
    await w.model.addFolder(music);
    await w.until(() => w.shows('Canciones'), 'canciones');
    await w.tap(find.byType(TrackRow).at(3));
    await w.until(() => w.player.playing, 'que suene');
    Future<void> rest() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Color page() =>
        Theme.of(tester.element(find.byType(Shell, skipOffstage: false)))
            .scaffoldBackgroundColor;
    final tabs = find.byKey(const ValueKey('apartados'));
    // Lo que se desliza hacia abajo; los apartados van a los lados.
    final panel = find.descendant(
      of: find.byType(ThemeEditor),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    Future<void> tab(String name) async {
      await w.tap(find.descendant(of: tabs, matching: find.text(name)));
      await rest();
    }

    Future<void> reach(Finder what) async {
      await tester.scrollUntilVisible(what, 120, scrollable: panel.first);
      await rest();
    }

    Future<void> top() async {
      await tester.drag(panel.first, const Offset(0, 4000));
      await rest();
    }

    // Ajustes lleva al tema.
    await w.tap(find.byTooltip('Ajustes'));
    await rest();
    expect(w.shows(w.files.folder), isTrue);
    await w.shot('t-0-ajustes');

    // Al final, qué es la app y de quién es cada parte.
    Finder within(Type page) => find
        .descendant(of: find.byType(page), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.text('Acerca de y licencias'),
      300,
      scrollable: within(SettingsPage),
    );
    await rest();
    await w.shot('t-0-ajustes-final');
    await w.tapText('Acerca de y licencias');
    await rest();
    expect(w.shows('Es un programa de código abierto'), isTrue);
    await w.shot('t-0-acerca');
    await w.tapText('Ver las licencias');
    await w.until(() => w.shows('addr2line') || w.shows('ahash'), 'la lista');
    await rest();
    await w.shot('t-0-licencias');
    // Las de Flutter no se cargan en las pruebas.
    for (final name in ['rusqlite', 'Letras de los temas']) {
      await tester.scrollUntilVisible(
        find.text(name),
        name == 'rusqlite' ? 600 : -600,
        scrollable: within(LicensesPage),
        maxScrolls: 200,
      );
      await w.tapText(name);
      await rest();
      expect(find.textContaining('Copyright'), findsWidgets);
      await w.shot('t-0-licencia-$name');
      await tester.binding.handlePopRoute();
      await rest();
    }
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await rest();
    }
    await tester.drag(within(SettingsPage), const Offset(0, 4000));
    await rest();
    await w.tapText('Tema');
    await rest();
    await w.shot('t-0-editor');

    // Un toque cambia la app entera, no solo el editor.
    await w.tapText('Día');
    await rest();
    expect(page(), const Color(0xFFFFFFFF));
    await w.shot('t-1-editor-dia');
    await w.tap(find.byTooltip('Deshacer'));
    expect(page(), const Color(0xFF000000));

    // Cada mando cambia lo suyo.
    await tab('Color');
    await reach(find.byTooltip('#4CC9F0'));
    await w.tap(find.byTooltip('#4CC9F0'));
    expect(w.themes.theme.accent, const Color(0xFF4CC9F0));
    // Uno de los que calcula la app, y otra vez de vuelta.
    await reach(find.text('Títulos y símbolos'));
    await w.tapText('Títulos y símbolos');
    await rest();
    await tester.enterText(find.byType(TextField), '#FFC91F');
    await w.tapText('Usar color');
    await rest();
    expect(w.themes.theme.titles, const Color(0xFFFFC91F));
    await w.shot('t-2-color');
    await w.tap(find.byTooltip('Títulos y símbolos: Automático'));
    await rest();
    expect(w.themes.theme.titles, isNull);

    // El de los bordes los pone si no había, y todo puede salir de la carátula.
    await reach(find.text('Color de los bordes'));
    expect(w.themes.theme.border, 0);
    await w.tapText('Color de los bordes');
    await rest();
    await tester.enterText(find.byType(TextField), '#4CC9F0');
    await w.tapText('Usar color');
    await rest();
    expect(w.themes.theme.border, 2);
    expect(w.themes.theme.line, const Color(0xFF4CC9F0));
    await w.shot('t-2-bordes');
    final before = w.themes.theme;
    for (final part in [
      'Texto',
      'Títulos y símbolos',
      'Tarjetas',
      'Mini reproductor',
      'Mandos del reproductor',
      'Color de los bordes',
    ]) {
      await top();
      await reach(find.byTooltip('$part: de la carátula'));
      await w.tap(find.byTooltip('$part: de la carátula'));
      await rest();
    }
    expect(
      w.themes.theme.dyed,
      {...Dye.values}..removeAll({Dye.background, Dye.second}),
    );
    await w.shot('t-2-caratula');
    await top();
    await w.tap(find.text('De la carátula').first);
    await rest();
    expect(w.themes.theme.dyed, contains(Dye.background));
    expect(page(), isNot(before.background));
    await w.shot('t-2-caratula-fondo');
    final worn = page();
    final last = w.player.current!.color;
    for (var i = 0; i < 6 && w.player.current!.color == last; i++) {
      await w.player.next();
      await rest();
    }
    expect(page(), isNot(worn));
    await w.themes.use(before.copyWith(line: () => null, border: 0));
    await rest();

    await tab('Fondo');
    await w.tapText('Degradado');
    await rest();
    expect(w.themes.theme.fill, Fill.gradient);
    await w.shot('t-2-fondo');
    await w.tapText('Liso');
    await tab('Letra');
    await w.tap(find.text('Fija').first);
    expect(w.themes.theme.font, AppFont.mono);
    await rest();
    await w.shot('t-2-letra');
    await tab('Reproductor');
    await w.tapText('Radio');
    await rest();
    expect(PlayerSkin.of(w.settings).id, 'radio');
    await reach(find.text('Aleatorio'));
    await w.tapText('Aleatorio');
    expect(w.themes.theme.shows(Part.shuffle), isFalse);
    await w.shot('t-2-reproductor');
    await tab('Formas');
    await reach(find.text('Compacta'));
    await w.tapText('Compacta');
    expect(w.themes.theme.density, Density.compact);
    await top();
    final slider = find.descendant(
      of: find
          .ancestor(of: find.text('Redondeo'), matching: find.byType(Column))
          .first,
      matching: find.byType(Slider),
    );
    await tester.tapAt(tester.getTopLeft(slider) + const Offset(4, 24));
    await rest();
    expect(w.themes.theme.roundness, lessThan(.1));
    await w.shot('t-2-mandos');

    // Un color a medida: se ve mientras se elige y, si se cancela, vuelve.
    await tab('Color');
    await reach(find.text('Color de fondo'));
    await w.tap(find.byTooltip('Otro color').first);
    await rest();
    await tester.enterText(find.byType(TextField), '#F4E9D8');
    await rest();
    expect(page(), const Color(0xFFF4E9D8));
    await w.shot('t-3-color');
    await tester.binding.handlePopRoute();
    await rest();
    expect(page(), const Color(0xFF000000));
    await w.tap(find.byTooltip('Otro color').first);
    await rest();
    await tester.enterText(find.byType(TextField), '#101840');
    await w.tapText('Usar color');
    await rest();
    expect(page(), const Color(0xFF101840));

    // Se guarda con nombre en su archivo, se borra y se recupera de él.
    await w.tapText('Guardar tema');
    await rest();
    await tester.enterText(find.byType(TextField), 'Medianoche');
    await w.tapText('Guardar');
    await rest();
    expect(w.themes.own.single.name, 'Medianoche');
    final mine = w.themes.theme;
    final file = File('${w.files.folder}/Medianoche.tema');
    expect(file.existsSync(), isTrue);
    final text = file.readAsStringSync();
    await tab('Temas');
    await reach(find.textContaining('Borrar «'));
    await w.shot('t-4-guardado');
    await w.tap(find.byTooltip('Abrir carpeta de temas'));
    await rest();
    expect(w.files.revealed, [w.files.folder]);
    await w.tap(find.textContaining('Borrar «'));
    await rest();
    await w.tapText('Borrar');
    await rest();
    expect(w.themes.own, isEmpty);
    expect(file.existsSync(), isFalse);
    await w.themes.use(AppTheme.night);
    w.files.opened = [text];
    await w.tap(find.byTooltip('Importar temas'));
    await rest();
    expect(w.themes.own.single, mine);
    expect(w.themes.theme, mine);
    expect(w.shows('«Medianoche» añadido'), isTrue);

    // Soltado en la ventana o tocado en otra app: igual, y lo que no vale se dice.
    w.files.receive!(['esto no es un tema']);
    await rest();
    expect(w.shows('Ese archivo no es un tema'), isTrue);
    expect(w.themes.theme, mine);
    // Copiado a la carpeta, aparece al volver al editor.
    File('${w.files.folder}/Copiado.tema').writeAsStringSync(
      text
          .replaceFirst('Medianoche', 'Copiado')
          .replaceFirst('#101840', '#401010'),
    );
    await tester.binding.handlePopRoute();
    await rest();
    expect(find.byType(SettingsPage), findsOneWidget);
    await w.tapText('Tema');
    await rest();
    await reach(find.text('Copiado'));
    expect(w.shows('Copiado'), isTrue);
    await w.shot('t-4-copiado');
    await tester.binding.handlePopRoute();
    await rest();

    // Otra carpeta: los temas van con ella.
    final other = '${w.files.folder} otra';
    w.files.chosen = other;
    await w.tapText('Cambiar carpeta');
    await rest();
    expect(w.shows(other), isTrue);
    expect(File('$other/Medianoche.tema').existsSync(), isTrue);
    await w.shot('t-4-carpeta');
    await w.tapText('Usar la de siempre');
    await rest();
    expect(w.shows(w.files.folder), isTrue);

    // En el móvil, sin carpeta: se elige, y se puede dejar.
    w.files.optional = true;
    w.files.has = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await rest();
    await w.shot('t-4-sin-carpeta');
    expect(w.shows(w.files.folder), isFalse);
    await w.tapText('Elegir carpeta de temas');
    await rest();
    expect(w.shows(other), isTrue);
    await w.shot('t-4-elegida');
    await w.tapText('Dejar de usarla');
    await rest();
    expect(w.files.has, isFalse);
    expect(w.shows('Elegir carpeta de temas'), isTrue);
    expect(w.themes.own.map((t) => t.name), contains('Medianoche'));
    w.files.optional = false;
    w.files.has = true;
    await w.themes.sync();
    await rest();

    // Las secciones: ocultar la abierta lleva a la primera que queda.
    final songs = find.descendant(
      of: find.byKey(const ValueKey(Section.songs)),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(songs);
    await rest();
    await w.tap(songs);
    await rest();
    expect(Section.barOf(w.settings), isNot(contains(Section.songs)));
    await w.shot('t-5-secciones');
    await tester.binding.handlePopRoute();
    await rest();
    expect(find.byType(SettingsPage), findsNothing);
    await w.shot('t-5-barra');
    await Section.keep(w.settings, Section.bar);
    await rest();
    await w.go(Section.songs);

    // Todos los temas, en la lista y en todos los reproductores.
    final sheet = tester.state<PlayerSheetState>(find.byType(PlayerSheet));
    for (final theme in AppTheme.included) {
      await w.themes.pick(theme);
      await rest();
      await w.shot('t-6-${theme.name}-lista');
      await w.tap(find.byType(MiniPlayer));
      await rest();
      expect(sheet.covering, isTrue);
      for (final skin in PlayerSkin.all) {
        // El claro y el de la app son los que más cambian: esos, en todos.
        final all = theme.name == 'Día' || theme.name == 'Eme';
        if (!all && skin.id != (theme.player ?? 'caratula')) continue;
        await skin.choose(w.settings);
        await rest();
        await w.shot('t-6-${theme.name}-${skin.id}');
      }
      await PlayerSkin.all.first.choose(w.settings);
      // Con rebote o sin él, se recoge del todo.
      await tester.dragFrom(const Offset(80, 300), const Offset(0, 500));
      await rest();
      await rest();
      expect(sheet.covering, isFalse, reason: theme.name);
    }

    // Cabe en todos los tamaños, también con la letra grande.
    await w.themes.use(AppTheme.included[1]);
    for (final (name, width, height, scale) in [
      ('ventana', 1280.0, 720.0, 1.0),
      ('mediana', 1000.0, 700.0, 1.0),
      ('tumbado', 740.0, 360.0, 1.0),
      ('estrecho', 320.0, 568.0, 1.6),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await w.size(width, height);
      await rest();
      await w.shot('t-7-$name-app');
      showThemeEditor(tester.element(find.byType(Shell))).ignore();
      await rest();
      await w.shot('t-7-$name-editor');
      await tab('Formas');
      await reach(find.text('Rebote'));
      await w.shot('t-7-$name-abajo');
      await w.press(LogicalKeyboardKey.escape);
      await rest();
      expect(find.byType(ThemeEditor), findsNothing, reason: name);
      showSettings(tester.element(find.byType(Shell))).ignore();
      await rest();
      await w.shot('t-7-$name-ajustes');
      await w.press(LogicalKeyboardKey.escape);
      await rest();
      expect(find.byType(SettingsPage), findsNothing, reason: name);
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();

    // Al abrir otro día, sigue puesto.
    await w.themes.use(mine);
    await w.close();
    AppTheme.current = AppTheme.night;
    await w.open();
    expect(w.themes.theme, mine);
    await w.show();
    await w.end();
  }, timeout: const Timeout(Duration(seconds: 480)));
}
