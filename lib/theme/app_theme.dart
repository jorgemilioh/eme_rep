import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Las que van con la app solo se leen del disco si se usan.
enum AppFont {
  system('Del sistema', null, null),
  serif('Con serifa', 'Georgia', 'serif'),
  mono('Fija', 'Consolas', 'monospace'),
  archivo('Archivo', 'Archivo'),
  atkinson('Atkinson', 'AtkinsonHyperlegible'),
  barlow('Barlow', 'BarlowCondensed'),
  bricolage('Bricolage', 'BricolageGrotesque'),
  fredoka('Fredoka', 'Fredoka'),
  marcellus('Marcellus', 'Marcellus'),
  nunito('Nunito', 'NunitoSans'),
  outfit('Outfit', 'Outfit'),
  pixelify('Pixelify', 'PixelifySans'),
  zilla('Zilla', 'ZillaSlab');

  const AppFont(this.label, this._windows, [this._android = _same]);

  static const _same = '=';

  final String label;
  final String? _windows;
  final String? _android;

  String? get family =>
      Platform.isAndroid && _android != _same ? _android : _windows;

  /// El grosor de los títulos. Las que solo vienen en normal no se engruesan a la fuerza: se
  /// emborronan, y en Pixelify la C parece una O.
  FontWeight get titles => switch (this) {
    pixelify || marcellus => FontWeight.w400,
    _ => FontWeight.w700,
  };
}

enum Density {
  compact('Compacta', 52, 64, 160),
  normal('Normal', 64, 80, 200),
  roomy('Amplia', 80, 100, 260);

  const Density(this.label, this.row, this.group, this.album);

  final String label;

  /// Alto de una canción y de un artista o lista, y ancho máximo de un álbum.
  final double row;
  final double group;
  final double album;
}

/// Lo que hay detrás de las listas.
enum Fill {
  plain('Liso'),
  gradient('Degradado'),
  cover('La carátula que suena'),
  image('Una imagen mía');

  const Fill(this.label);
  final String label;
}

enum CoverShape {
  theme('Según el redondeo'),
  square('Cuadrada'),
  circle('Redonda');

  const CoverShape(this.label);
  final String label;
}

enum PlayShape {
  theme('Según el redondeo'),
  circle('Redondo'),
  square('Cuadrado'),
  bare('Sin fondo');

  const PlayShape(this.label);
  final String label;
}

/// Una tarjeta que flota o que va de lado a lado, pegada al borde.
enum BarShape {
  floating('Flotante'),
  full('De lado a lado');

  const BarShape(this.label);
  final String label;
}

/// Qué secciones llevan su nombre en la barra del móvil.
enum BarNames {
  open('La abierta'),
  all('Todas'),
  none('Ninguna');

  const BarNames(this.label);
  final String label;
}

/// Lo que se puede quitar de los reproductores.
enum Part {
  shuffle('Aleatorio'),
  repeat('Repetir'),
  like('Favorita'),
  times('Tiempos'),
  next('Lo que viene después');

  const Part(this.label);
  final String label;
}

/// Los colores que pueden salir de la carátula que suena. El acento no está: el suyo es el de cada
/// carátula mientras no se elija otro.
enum Dye { background, second, ink, titles, card, mini, panel, line }

/// El aspecto de la app. Todo lo demás (textos, superficies, contraste) se calcula a partir de él.
@immutable
class AppTheme {
  const AppTheme({
    required this.name,
    this.background = const Color(0xFF000000),
    this.accent,
    this.ink,
    this.card,
    this.titles,
    this.mini,
    this.panel,
    this.line,
    this.dyed = const {},
    this.tint = true,
    this.backdrop = 1,
    this.fill = Fill.plain,
    this.second,
    this.image,
    this.fillSeen = .6,
    this.font = AppFont.system,
    this.titleFont,
    this.textSize = 1,
    this.density = Density.normal,
    this.columns = 0,
    this.roundness = 1,
    this.border = 0,
    this.coverShape = CoverShape.theme,
    this.playShape = PlayShape.theme,
    this.barHeight = 4,
    this.hidden = const {},
    this.miniShape = BarShape.floating,
    this.sectionShape = BarShape.floating,
    this.names = BarNames.open,
    this.player,
    this.speed = 1,
    this.bounce = 0,
  });

  /// Nunca falla: lo que falte o no valga queda como en [night]. `null` si no es un tema.
  static AppTheme? parse(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      return null;
    }
    return data is Map<String, Object?> && data['formato'] == _format
        ? AppTheme._read(data)
        : null;
  }

  factory AppTheme._read(Map<String, Object?> data) {
    double number(String key, double other, double low, double high) =>
        switch (data[key]) {
          final num n when n.isFinite => n.toDouble().clamp(low, high),
          _ => other,
        };
    T? any<T extends Enum>(String key, List<T> all) =>
        all.where((e) => e.name == data[key]).firstOrNull;
    // Un nombre de archivo o de reproductor, nunca una ruta.
    String? word(String key) => switch (data[key]) {
      final String s when RegExp(r'^[a-z0-9]{1,40}$').hasMatch(s) => s,
      _ => null,
    };
    final name = switch (data['nombre']) {
      final String s => s.trim(),
      _ => '',
    };
    final hidden = data['ocultos'];
    final dyed = data['deCaratula'];
    return AppTheme(
      name: name.length > nameLimit ? name.substring(0, nameLimit) : name,
      background: colorOf(data['fondo']) ?? night.background,
      accent: colorOf(data['acento']),
      ink: colorOf(data['texto']),
      card: colorOf(data['tarjetas']),
      titles: colorOf(data['titulos']),
      mini: colorOf(data['mini']),
      panel: colorOf(data['panel']),
      line: colorOf(data['colorBorde']),
      dyed: dyed is List
          ? {...Dye.values.where((d) => dyed.contains(d.name))}
          : night.dyed,
      tint: data['tinte'] != false,
      backdrop: number('caratulaDeFondo', night.backdrop, 0, 1),
      fill: any('relleno', Fill.values) ?? night.fill,
      second: colorOf(data['fondo2']),
      image: word('imagen'),
      fillSeen: number('rellenoSeVe', night.fillSeen, 0, 1),
      font: any('letra', AppFont.values) ?? night.font,
      titleFont: any('letraTitulos', AppFont.values),
      textSize: number('tamanoLetra', night.textSize, minText, maxText),
      density: any('densidad', Density.values) ?? night.density,
      columns: number('columnas', 0, 0, maxColumns).round(),
      roundness: number('redondeo', night.roundness, 0, maxRoundness),
      border: number('borde', night.border, 0, maxBorder),
      coverShape: any('formaCaratula', CoverShape.values) ?? night.coverShape,
      playShape: any('botonPlay', PlayShape.values) ?? night.playShape,
      barHeight: number('grosorBarra', night.barHeight, minBar, maxBar),
      hidden: hidden is List
          ? {...Part.values.where((p) => hidden.contains(p.name))}
          : night.hidden,
      miniShape: any('miniForma', BarShape.values) ?? night.miniShape,
      sectionShape: any('barraForma', BarShape.values) ?? night.sectionShape,
      names: any('barraNombres', BarNames.values) ?? night.names,
      player: word('reproductor'),
      speed: number('velocidad', night.speed, minSpeed, maxSpeed),
      bounce: number('rebote', night.bounce, 0, 1),
    );
  }

  static const _format = 'reproductor-tema';
  static const nameLimit = 40;
  static const maxRoundness = 1.5;
  static const maxBorder = 4.0;
  static const maxColumns = 5.0;
  static const minBar = 2.0;
  static const maxBar = 14.0;
  static const minText = .85;
  static const maxText = 1.3;
  static const minSpeed = .5;
  static const maxSpeed = 2.0;

  static const night = AppTheme(name: 'Noche');

  /// Los que trae la app.
  static const included = [
    night,
    AppTheme(name: 'Día', background: Color(0xFFFFFFFF)),
    AppTheme(
      name: 'Eme',
      accent: Color(0xFFFFC91F),
      card: Color(0xFF171717),
      titles: Color(0xFFFFC91F),
      mini: Color(0xFFFFC91F),
      panel: Color(0xFFFFC91F),
      tint: false,
      backdrop: 0,
      font: AppFont.bricolage,
      playShape: PlayShape.circle,
      barHeight: 8,
      player: 'minimo',
    ),
    AppTheme(
      name: 'Grafito',
      background: Color(0xFF1B1D20),
      tint: false,
      backdrop: 0,
      density: Density.compact,
      roundness: .35,
      speed: 1.4,
    ),
    AppTheme(
      name: 'Bosque',
      background: Color(0xFF0B1F17),
      accent: Color(0xFFC6F06A),
      font: AppFont.serif,
      density: Density.roomy,
      backdrop: .6,
    ),
    AppTheme(
      name: 'Hielo',
      background: Color(0xFFE3EEF5),
      accent: Color(0xFF0B5C8A),
      roundness: 1.5,
      bounce: .4,
    ),
    AppTheme(
      name: 'Terminal',
      background: Color(0xFF05070A),
      accent: Color(0xFF5CF2A0),
      tint: false,
      backdrop: 0,
      font: AppFont.mono,
      density: Density.compact,
      roundness: 0,
      speed: 2,
    ),
    AppTheme(
      name: 'Casete',
      background: Color(0xFFD5DCDD),
      accent: Color(0xFFB3202C),
      tint: false,
      backdrop: 0,
      font: AppFont.barlow,
      textSize: 1.1,
      roundness: .35,
      player: 'casete',
    ),
    AppTheme(
      name: 'Chicle',
      background: Color(0xFFFFCFE1),
      accent: Color(0xFFA8004B),
      tint: false,
      backdrop: 0,
      font: AppFont.fredoka,
      roundness: 1.5,
      bounce: .35,
      player: 'cd',
    ),
    AppTheme(
      name: 'Pradera',
      background: Color(0xFFD6EDBE),
      accent: Color(0xFF0B5AA0),
      tint: false,
      backdrop: 0,
      font: AppFont.nunito,
      roundness: 1.4,
      player: 'caratula',
    ),
    AppTheme(
      name: 'Hormigón',
      background: Color(0xFFAEB4B5),
      accent: Color(0xFF1F1FD6),
      tint: false,
      backdrop: 0,
      font: AppFont.archivo,
      roundness: 0,
      border: 3,
      barHeight: 8,
      speed: 1.6,
      player: 'poster',
    ),
    AppTheme(
      name: 'Directo',
      background: Color(0xFFA81026),
      accent: Color(0xFFFFE08A),
      tint: false,
      backdrop: 0,
      font: AppFont.archivo,
      roundness: .5,
      player: 'poster',
    ),
    AppTheme(
      name: 'Arrecife',
      background: Color(0xFF06363D),
      accent: Color(0xFFFF9E8A),
      tint: false,
      backdrop: 0,
      font: AppFont.outfit,
      roundness: 1.2,
      player: 'vinilo',
    ),
    AppTheme(
      name: 'Radio',
      background: Color(0xFF2C1B12),
      accent: Color(0xFFF4B942),
      tint: false,
      backdrop: 0,
      font: AppFont.zilla,
      roundness: .5,
      player: 'radio',
    ),
    AppTheme(
      name: 'Recreativa',
      background: Color(0xFF1C1A8C),
      accent: Color(0xFFFFE14D),
      tint: false,
      backdrop: 0,
      // Los textos, no: en pequeño, sus cifras se confunden.
      font: AppFont.archivo,
      titleFont: AppFont.pixelify,
      roundness: 0,
      border: 2,
      barHeight: 8,
      speed: 1.6,
      player: 'casete',
    ),
    AppTheme(
      name: 'Discoteca',
      background: Color(0xFF3A0F4F),
      accent: Color(0xFFFF9A3D),
      tint: false,
      backdrop: 0,
      font: AppFont.outfit,
      roundness: 1.5,
      bounce: .35,
      player: 'cd',
    ),
    AppTheme(
      name: 'Teatro',
      background: Color(0xFF32091A),
      accent: Color(0xFFE5C07B),
      tint: false,
      backdrop: 0,
      font: AppFont.marcellus,
      roundness: .2,
      border: 1,
      speed: .8,
      player: 'vinilo',
    ),
    AppTheme(
      name: 'Contraste',
      accent: Color(0xFFFFFFFF),
      tint: false,
      backdrop: 0,
      font: AppFont.atkinson,
      textSize: 1.15,
      density: Density.roomy,
      roundness: .6,
      border: 2,
      barHeight: 8,
      player: 'minimo',
    ),
  ];

  /// El que está puesto, ya con los colores de la carátula. Lo cambia solo `ThemeModel`.
  static AppTheme current = night;

  /// Vacío mientras no se guarda.
  final String name;
  final Color background;

  /// `null`: el de cada carátula.
  final Color? accent;

  // Los que sean `null` se calculan a partir del fondo.
  final Color? ink;
  final Color? card;
  final Color? titles;
  final Color? mini;

  /// El de la tarjeta de los mandos en el reproductor; `null`, sin tarjeta.
  final Color? panel;

  /// El de los bordes; `null`, el del texto.
  final Color? line;

  /// Los que salen de la carátula que suena. Mientras no suene nada, valen los de arriba.
  final Set<Dye> dyed;

  /// Si las tarjetas toman el color de la carátula.
  final bool tint;

  /// Cuánto se ve la carátula borrosa detrás del reproductor.
  final double backdrop;
  final Fill fill;

  /// Donde acaba el degradado; `null`, uno cercano al fondo.
  final Color? second;

  /// La copia de la app de la imagen de fondo. Es de este dispositivo: no se comparte.
  final String? image;

  /// Cuánto se ve lo de detrás, hasta donde aún se lee.
  final double fillSeen;
  final AppFont font;

  /// `null`: la misma.
  final AppFont? titleFont;
  final double textSize;
  final Density density;

  /// Álbumes por fila en un móvil; con 0, según la densidad.
  final int columns;
  final double roundness;
  final double border;
  final CoverShape coverShape;
  final PlayShape playShape;
  final double barHeight;
  final Set<Part> hidden;
  final BarShape miniShape;
  final BarShape sectionShape;
  final BarNames names;

  /// El reproductor que pone; `null`, el que haya elegido el usuario.
  final String? player;
  final double speed;
  final double bounce;

  bool shows(Part part) => !hidden.contains(part);

  /// Lo que en este tema puede ser «nada» llega dentro de una función, para poder quitarlo.
  AppTheme copyWith({
    String name = '',
    Color? background,
    Color? Function()? accent,
    Color? Function()? ink,
    Color? Function()? card,
    Color? Function()? titles,
    Color? Function()? mini,
    Color? Function()? panel,
    Color? Function()? line,
    Set<Dye>? dyed,
    bool? tint,
    double? backdrop,
    Fill? fill,
    Color? Function()? second,
    String? Function()? image,
    double? fillSeen,
    AppFont? font,
    AppFont? Function()? titleFont,
    double? textSize,
    Density? density,
    int? columns,
    double? roundness,
    double? border,
    CoverShape? coverShape,
    PlayShape? playShape,
    double? barHeight,
    Set<Part>? hidden,
    BarShape? miniShape,
    BarShape? sectionShape,
    BarNames? names,
    String? Function()? player,
    double? speed,
    double? bounce,
  }) {
    T? or<T>(T? Function()? fresh, T? now) => fresh == null ? now : fresh();
    return AppTheme(
      name: name,
      background: background ?? this.background,
      accent: or(accent, this.accent),
      ink: or(ink, this.ink),
      card: or(card, this.card),
      titles: or(titles, this.titles),
      mini: or(mini, this.mini),
      panel: or(panel, this.panel),
      line: or(line, this.line),
      dyed: dyed ?? this.dyed,
      tint: tint ?? this.tint,
      backdrop: backdrop ?? this.backdrop,
      fill: fill ?? this.fill,
      second: or(second, this.second),
      image: or(image, this.image),
      fillSeen: fillSeen ?? this.fillSeen,
      font: font ?? this.font,
      titleFont: or(titleFont, this.titleFont),
      textSize: textSize ?? this.textSize,
      density: density ?? this.density,
      columns: columns ?? this.columns,
      roundness: roundness ?? this.roundness,
      border: border ?? this.border,
      coverShape: coverShape ?? this.coverShape,
      playShape: playShape ?? this.playShape,
      barHeight: barHeight ?? this.barHeight,
      hidden: hidden ?? this.hidden,
      miniShape: miniShape ?? this.miniShape,
      sectionShape: sectionShape ?? this.sectionShape,
      names: names ?? this.names,
      player: or(player, this.player),
      speed: speed ?? this.speed,
      bounce: bounce ?? this.bounce,
    );
  }

  /// Como sale de este dispositivo: sin la imagen, que no viaja con el tema.
  AppTheme get portable =>
      image == null ? this : copyWith(name: name, image: () => null);

  Map<String, Object?> toJson() => {
    'formato': _format,
    'nombre': name,
    'fondo': hex(background),
    'acento': _hexOr(accent),
    'texto': _hexOr(ink),
    'tarjetas': _hexOr(card),
    'titulos': _hexOr(titles),
    'mini': _hexOr(mini),
    'panel': _hexOr(panel),
    'colorBorde': _hexOr(line),
    'deCaratula': [
      for (final d in Dye.values)
        if (dyed.contains(d)) d.name,
    ],
    'tinte': tint,
    'caratulaDeFondo': backdrop,
    'relleno': fill.name,
    'fondo2': _hexOr(second),
    if (image != null) 'imagen': image,
    'rellenoSeVe': fillSeen,
    'letra': font.name,
    'letraTitulos': titleFont?.name,
    'tamanoLetra': textSize,
    'densidad': density.name,
    'columnas': columns,
    'redondeo': roundness,
    'borde': border,
    'formaCaratula': coverShape.name,
    'botonPlay': playShape.name,
    'grosorBarra': barHeight,
    'ocultos': [
      for (final p in Part.values)
        if (hidden.contains(p)) p.name,
    ],
    'miniForma': miniShape.name,
    'barraForma': sectionShape.name,
    'barraNombres': names.name,
    'reproductor': player,
    'velocidad': speed,
    'rebote': bounce,
  };

  static String? _hexOr(Color? c) => c == null ? null : hex(c);

  static String hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static Color? colorOf(Object? text) {
    if (text is! String) return null;
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(text.trim());
    return match == null
        ? null
        : Color(0xFF000000 | int.parse(match[1]!, radix: 16));
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppTheme && jsonEncode(this) == jsonEncode(other);

  @override
  int get hashCode => jsonEncode(this).hashCode;
}
