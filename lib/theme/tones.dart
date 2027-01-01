import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// [theme] con los colores que salen de la carátula ya puestos. Cada uno lleva el tono de [rgb] y la
/// luz que le toca: el fondo sigue siendo claro u oscuro como el del tema.
AppTheme dressed(AppTheme theme, int? rgb) {
  if (theme.dyed.isEmpty) return theme;
  if (rgb == null) {
    // La tarjeta de los mandos no aparece y desaparece según la canción tenga carátula.
    return theme.panel == null && theme.dyed.contains(Dye.panel)
        ? theme.copyWith(
            name: theme.name,
            panel: () =>
                Color.lerp(theme.background, Tones.on(theme.background), .14),
          )
        : theme;
  }
  final cover = HSLColor.fromColor(Color(0xFF000000 | rgb));
  final light = Tones.on(theme.background) == Tones._black;
  final base = HSLColor.fromColor(theme.background).lightness;
  Color tone(double most, double low, double high, [double? wanted]) => cover
      .withSaturation(min(cover.saturation, most))
      .withLightness((wanted ?? cover.lightness).clamp(low, high))
      .toColor();
  Color? or(Dye dye, Color? now, Color Function() fresh) =>
      theme.dyed.contains(dye) ? fresh() : now;
  // Lo que se pinta encima del fondo: que se vea de qué color es, y que destaque.
  Color mark() => light ? tone(.8, .3, .42) : tone(.8, .7, .82);
  Color block() => light ? tone(.8, .3, .6) : tone(.8, .4, .75);
  return theme.copyWith(
    name: theme.name,
    background: or(
      Dye.background,
      theme.background,
      () => light ? tone(.55, .84, .93, base) : tone(.55, .13, .3, base),
    ),
    second: () => or(
      Dye.second,
      theme.second,
      () => light ? tone(.7, .74, .74) : tone(.7, .34, .34),
    ),
    ink: () => or(
      Dye.ink,
      theme.ink,
      () => light ? tone(.6, .16, .16) : tone(.6, .88, .88),
    ),
    titles: () => or(Dye.titles, theme.titles, mark),
    card: () => or(
      Dye.card,
      theme.card,
      () => light ? tone(.55, .8, .8) : tone(.55, .22, .22),
    ),
    mini: () => or(Dye.mini, theme.mini, block),
    panel: () => or(Dye.panel, theme.panel, block),
    line: () => or(Dye.line, theme.line, mark),
  );
}

/// Colores de la app, calculados a partir del tema para que siempre se lean.
/// El acento solo marca lo que suena y cómo ponerlo.
abstract final class Tones {
  static const _black = Color(0xFF000000);
  static const _white = Color(0xFFFFFFFF);

  /// Se calculan una vez por tema: se piden en cada fila de cada lista.
  static _Palette? _last;
  static _Palette get _now {
    final theme = AppTheme.current;
    final last = _last;
    return last != null && identical(last.theme, theme)
        ? last
        : _last = _Palette(theme);
  }

  static Color get background => AppTheme.current.background;

  /// Si el tema es claro: manda qué texto se lee mejor sobre el fondo.
  static bool get light => _now.light;

  static Color get text => _now.text;
  static Color get surface => _now.surface;
  static Color get muted => _now.muted;

  /// Los títulos y los símbolos de la app.
  static Color get titles => _now.titles ?? _now.text;

  /// Si el tema les da un color propio.
  static bool get titled => _now.titles != null;

  /// El de los bordes. Son un adorno: el elegido se pone tal cual.
  static Color get line => AppTheme.current.line ?? text;

  /// El otro extremo del degradado.
  static Color get second => _now.second;

  /// Cuánto tapa el fondo lo que haya detrás, para que se siga leyendo.
  static double get cloak => _now.cloak;

  /// Lo que se pone sobre una imagen para leer encima.
  static Color get veil => light ? _white : _black;

  /// Negro o blanco, lo que más destaque.
  static Color on(Color color) =>
      contrast(color, _black) >= contrast(color, _white) ? _black : _white;

  static double contrast(Color a, Color b) {
    final x = a.computeLuminance(), y = b.computeLuminance();
    return (max(x, y) + .05) / (min(x, y) + .05);
  }

  /// El de la carátula o el del tema, movido lo justo para distinguirse del fondo.
  static Color accent(int? rgb) => _now.accents[rgb] ??= _now.accentOf(rgb);

  /// Color de las tarjetas de una canción, para poner el texto encima.
  static Color deep(int? rgb) => _now.deeps[rgb] ??= _now.deepOf(rgb);

  /// El fondo del reproductor grande.
  static Color stage(int? rgb) =>
      AppTheme.current.tint && rgb != null ? deep(rgb) : background;

  /// La tarjeta de lo que suena.
  static Color mini(int? rgb) => AppTheme.current.mini ?? deep(rgb);

  /// Texto secundario teñido con el fondo sobre el que va.
  static Color mutedOn(Color background) {
    final ink = _readable(text, [background]);
    return _soften(background, ink, light ? .66 : .72, [background]);
  }

  /// El color de los títulos sobre otro fondo, si ahí se lee.
  static Color titlesOn(Color background) {
    final wanted = _now.titles;
    return wanted != null && contrast(wanted, background) >= 3
        ? wanted
        : _readable(text, [background]);
  }

  /// [wanted] si se lee sobre todos los de [under]; si no, negro o blanco.
  static Color _readable(Color wanted, List<Color> under) =>
      under.every((u) => contrast(wanted, u) >= 4.5) ? wanted : on(under.first);

  /// Lo más parecido a [from], yendo hacia [text], que aún se lee sobre [under].
  static Color _soften(
    Color from,
    Color text,
    double start,
    List<Color> under,
  ) {
    for (var t = start; t < 1; t += .04) {
      final color = Color.lerp(from, text, t)!;
      if (under.every((u) => contrast(color, u) >= 4.5)) return color;
    }
    return text;
  }

  /// [wanted] aclarado u oscurecido hasta que destaca [least] veces sobre [under].
  static Color _shifted(Color wanted, List<Color> under, double least) {
    if (under.every((u) => contrast(wanted, u) >= least)) return wanted;
    var c = HSLColor.fromColor(wanted);
    // Hacia donde esté el texto que mejor se lee ahí.
    final step = on(under.first) == _black ? -.04 : .04;
    while (under.any((u) => contrast(c.toColor(), u) < least)) {
      final next = (c.lightness + step).clamp(0.0, 1.0);
      if (next == c.lightness) break;
      c = c.withLightness(next);
    }
    return c.toColor();
  }
}

class _Palette {
  _Palette(this.theme);

  final AppTheme theme;
  final Map<int?, Color> accents = {};
  final Map<int?, Color> deeps = {};

  Color get _bg => theme.background;

  late final Color _natural = Tones.on(_bg);
  late final bool light = _natural == Tones._black;
  late final Color text = theme.ink == null
      ? _natural
      : Tones._shifted(theme.ink!, [_bg], 4.5);

  /// Si en [color] se lee el texto, y es tan claro u oscuro como el fondo: uno negro sobre
  /// blanco dejaría sin sitio al acento, que tiene que verse en los dos.
  bool _near(Color color, double least) =>
      Tones.contrast(color, text) >= least &&
      Tones.contrast(color, _natural) >= 4.5;

  late final Color surface = () {
    if (theme.card case final card?) {
      // La que se eligió, acercada al fondo si encima no se leería.
      for (var t = 0.0; t < 1; t += .05) {
        final color = Color.lerp(card, _bg, t)!;
        if (_near(color, 4.5)) return color;
      }
      return _bg;
    }
    final near = Color.lerp(_bg, _natural, light ? .06 : .09)!;
    // Con un fondo de tono medio, acercarse al texto lo haría ilegible: se aleja.
    return Tones.contrast(near, text) >= 4.5
        ? near
        : Color.lerp(_bg, light ? Tones._white : Tones._black, .12)!;
  }();

  late final Color second = () {
    final hsl = HSLColor.fromColor(_bg);
    final wanted =
        theme.second ??
        hsl
            .withLightness((hsl.lightness + (light ? -.14 : .16)).clamp(0, 1))
            .toColor();
    for (var t = 0.0; t < 1; t += .05) {
      final color = Color.lerp(wanted, _bg, t)!;
      if (_near(color, 5)) return color;
    }
    return _bg;
  }();

  /// Lo más contrario que puede haber en una imagen de fondo, ya tapado.
  late final (double, Color) _worst = () {
    final pixel = light ? Tones._black : Tones._white;
    for (var a = .4; a < 1; a += .02) {
      final color = Color.lerp(pixel, _bg, a)!;
      if (Tones.contrast(color, text) >= 5) {
        return (a, color);
      }
    }
    return (1.0, _bg);
  }();

  bool get _pictured => theme.fill == Fill.cover || theme.fill == Fill.image;

  late final double cloak = 1 - (1 - _worst.$1) * theme.fillSeen;

  /// Todo sobre lo que puede caer un texto de la app.
  late final List<Color> _under = [
    _bg,
    surface,
    if (theme.fill == Fill.gradient) second,
    if (_pictured) _worst.$2,
  ];

  late final Color muted = Tones._soften(_bg, text, .62, _under);

  /// Van grandes: les basta con destacar 3 veces.
  late final Color? titles = theme.titles == null
      ? null
      : Tones._shifted(theme.titles!, _under, 3);

  static HSLColor? _hsl(int? rgb) =>
      rgb == null ? null : HSLColor.fromColor(Color(0xFF000000 | rgb));

  Color accentOf(int? rgb) {
    final fixed = theme.accent;
    var c = _hsl(rgb);
    if (fixed == null) {
      if (c == null) return text;
      c = c
          .withSaturation(c.saturation.clamp(0, .8))
          .withLightness(
            light ? c.lightness.clamp(.3, .42) : c.lightness.clamp(.7, .82),
          );
    }
    return Tones._shifted(fixed ?? c!.toColor(), [
      ..._under,
      Tones.deep(rgb),
    ], 3);
  }

  Color deepOf(int? rgb) {
    final c = theme.tint ? _hsl(rgb) : null;
    if (c == null) return surface;
    final color = c
        .withSaturation(c.saturation.clamp(0, .55))
        .withLightness(light ? .86 : .2)
        .toColor();
    // Con un texto de otro color puede no leerse: entonces, sin teñir.
    return Tones.contrast(color, text) >= 4.5 ? color : surface;
  }
}

/// Los colores para escribir y dibujar sobre una superficie.
@immutable
class Shade {
  const Shade._({
    required this.ground,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
  });

  /// Sobre la canción que suena, con el color de su carátula.
  factory Shade.song(int? rgb, {Color? on}) {
    final ground = on ?? Tones.stage(rgb);
    final accent = Tones.accent(rgb);
    return Shade._(
      ground: ground,
      text: Tones._readable(Tones.text, [ground]),
      muted: Tones.mutedOn(ground),
      accent: accent,
      onAccent: Tones.on(accent),
    );
  }

  /// Sobre una tarjeta de un color elegido: todo va en el que mejor se lea encima.
  factory Shade.block(Color ground) {
    final text = Tones.on(ground);
    return Shade._(
      ground: ground,
      text: text,
      muted: Tones._soften(ground, text, .72, [ground]),
      accent: text,
      onAccent: Tones.contrast(ground, text) >= 4.5 ? ground : Tones.on(text),
    );
  }

  final Color ground;
  final Color text;
  final Color muted;

  /// Lo avanzado y el botón de reproducir.
  final Color accent;

  /// Lo que falta por avanzar.
  Color get rest => text.withValues(alpha: .24);

  /// Lo que va dentro del botón de reproducir.
  final Color onAccent;

  /// El de la tarjeta en la que está, si está en una.
  static Shade of(BuildContext context, int? rgb) =>
      context.dependOnInheritedWidgetOfExactType<ShadeBlock>()?.ink ??
      Shade.song(rgb);
}

/// Una tarjeta de color: lo de dentro se escribe con [ink].
class ShadeBlock extends InheritedWidget {
  const ShadeBlock({super.key, required this.ink, required super.child});

  final Shade ink;

  /// El texto de la tarjeta en la que está o, si no está en ninguna, el de la app.
  static Color textOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShadeBlock>()?.ink.text ??
      Tones.text;

  @override
  bool updateShouldNotify(ShadeBlock old) =>
      old.ink.ground != ink.ground || old.ink.accent != ink.accent;
}

abstract final class Texts {
  static AppFont get _titles =>
      AppTheme.current.titleFont ?? AppTheme.current.font;
  static TextStyle get title => TextStyle(
    fontSize: 32,
    height: 1.15,
    fontWeight: _titles.titles,
    letterSpacing: -.6,
    fontFamily: AppTheme.current.titleFont?.family,
    color: Tones.titled ? Tones.titles : null,
  );
  static const row = TextStyle(fontSize: 16, height: 1.3);
  static TextStyle get detail =>
      TextStyle(fontSize: 14, height: 1.3, color: Tones.muted);
}

/// Un radio con el redondeo del tema.
double curved(double radius) => radius * AppTheme.current.roundness;
BorderRadius round(double radius) => BorderRadius.circular(curved(radius));

/// El de una carátula de lado [side]; sin él, vale para cualquiera.
double coverCorner(double radius, [double side = 2000]) =>
    switch (AppTheme.current.coverShape) {
      CoverShape.theme => curved(radius),
      CoverShape.square => 0,
      CoverShape.circle => side / 2,
    };

/// El borde que el tema pone a las tarjetas y las carátulas.
BorderSide get edgeLine => AppTheme.current.border == 0
    ? BorderSide.none
    : BorderSide(color: Tones.line, width: AppTheme.current.border);

/// La forma de las tarjetas, con su borde.
OutlinedBorder cardShape(double radius) =>
    RoundedRectangleBorder(borderRadius: round(radius), side: edgeLine);

/// La forma de los paneles que salen de abajo.
ShapeBorder get sheetShape => RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(curved(32))),
  side: edgeLine,
);

/// La forma del botón de reproducir; `null`, sin fondo.
OutlinedBorder? playBorder(double side) => switch (AppTheme.current.playShape) {
  PlayShape.theme => RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(min(side / 2, curved(side / 2))),
  ),
  PlayShape.circle => const CircleBorder(),
  PlayShape.square => const RoundedRectangleBorder(),
  PlayShape.bare => null,
};

/// La letra más grande o más pequeña del tema, sobre la que pida el sistema.
class ThemeScaler extends TextScaler {
  const ThemeScaler(this.system, this.times);

  static TextScaler over(TextScaler system) {
    final times = AppTheme.current.textSize;
    return times == 1 ? system : ThemeScaler(system, times);
  }

  final TextScaler system;
  final double times;

  @override
  double scale(double fontSize) => system.scale(fontSize) * times;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => system.textScaleFactor * times;

  @override
  bool operator ==(Object other) =>
      other is ThemeScaler && other.system == system && other.times == times;

  @override
  int get hashCode => Object.hash(system, times);
}

/// Los iconos de las barras del sistema, para que se vean sobre el fondo.
SystemUiOverlayStyle get systemBars {
  final icons = Tones.light ? Brightness.dark : Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    systemNavigationBarColor: Tones.background,
    systemNavigationBarIconBrightness: icons,
  );
}

ThemeData appTheme() {
  final scheme = Tones.light
      ? const ColorScheme.light()
      : const ColorScheme.dark();
  return ThemeData(
    brightness: scheme.brightness,
    fontFamily: AppTheme.current.font.family,
    scaffoldBackgroundColor: Tones.background,
    // El de Android lleva grano y los bordes difuminados: aquí se ve borroso.
    splashFactory: InkRipple.splashFactory,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    colorScheme: scheme.copyWith(
      primary: Tones.text,
      onPrimary: Tones.background,
      secondaryContainer: Tones.text,
      onSecondaryContainer: Tones.background,
      surface: Tones.background,
      onSurface: Tones.text,
      onSurfaceVariant: Tones.muted,
      outline: Tones.muted,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        shape: RoundedRectangleBorder(borderRadius: round(24)),
        textStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          fontFamily: AppTheme.current.font.family,
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: Tones.text),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Tones.surface,
      shape: cardShape(32),
    ),
    snackBarTheme: SnackBarThemeData(
      shape: cardShape(20),
      behavior: SnackBarBehavior.floating,
      backgroundColor: Tones.surface,
      contentTextStyle: TextStyle(
        fontSize: 14,
        color: Tones.text,
        fontFamily: AppTheme.current.font.family,
      ),
    ),
  );
}
