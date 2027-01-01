import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../library/library_model.dart';
import '../library/track_list.dart';
import '../player/skins/player_skin.dart';
import '../player/skins/skin_picker.dart';
import '../src/rust/api/library.dart';
import 'app_theme.dart';
import 'color_sheet.dart';
import 'theme_folder.dart';
import 'theme_model.dart';
import 'tones.dart';

/// Los cambios se ven al momento en toda la app, incluido el propio editor.
Future<void> showThemeEditor(BuildContext context) {
  unawaited(Scope.of(context).themes.sync());
  return showOver(context, const ThemeEditor());
}

class ThemeEditor extends StatelessWidget {
  const ThemeEditor({super.key});

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.pop(context),
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): Scope.of(
        context,
      ).themes.undo,
    },
    child: FocusScope(
      autofocus: true,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const _Bar(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final side =
                        box.maxWidth >= 700 && box.maxWidth > box.maxHeight;
                    final controls = Material(
                      color: Tones.surface,
                      borderRadius: side
                          ? round(32)
                          : BorderRadius.vertical(
                              top: Radius.circular(curved(32)),
                            ),
                      clipBehavior: Clip.antiAlias,
                      child: const _Controls(),
                    );
                    if (side) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 12, 12),
                        child: Row(
                          children: [
                            const Expanded(child: _Preview(wide: true)),
                            const SizedBox(width: 24),
                            SizedBox(
                              width: (box.maxWidth * .45).clamp(320, 460),
                              child: controls,
                            ),
                          ],
                        ),
                      );
                    }
                    return Column(
                      children: [
                        SizedBox(
                          height: (box.maxHeight * .32).clamp(140, 320),
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
                            child: _Preview(wide: false),
                          ),
                        ),
                        Expanded(child: controls),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Bar extends StatelessWidget {
  const _Bar();

  Future<void> _import(BuildContext context) async {
    final themes = Scope.of(context).themes;
    try {
      final texts = await themes.files.open(await themes.folder());
      if (texts.isEmpty) return;
      final added = await themes.import(texts);
      if (context.mounted) notice(context, importNotice(added, texts.length));
    } on Exception catch (e) {
      if (context.mounted) notice(context, 'No se pudo abrir el archivo: $e');
    }
  }

  Future<void> _share(BuildContext context) async {
    final themes = Scope.of(context).themes;
    final theme = themes.theme.name.isEmpty
        ? themes.theme.copyWith(name: 'Mi tema')
        : themes.theme;
    try {
      await themes.files.share(
        ThemeFolder.fileOf(theme),
        ThemeFolder.textOf(theme),
      );
    } on Exception catch (e) {
      if (context.mounted) notice(context, 'No se pudo compartir: $e');
    }
  }

  Future<void> _reveal(BuildContext context) async {
    final themes = Scope.of(context).themes;
    // La crea si aún no existe.
    await themes.sync();
    if (themes.folderWorks) {
      await themes.files.reveal(await themes.folder());
    } else if (context.mounted) {
      notice(context, 'No se puede usar la carpeta. Elige otra en Ajustes.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final themes = Scope.of(context).themes;
    return OverBar(
      'Tema',
      actions: [
        IconButton(
          tooltip: 'Deshacer',
          onPressed: themes.canUndo ? themes.undo : null,
          icon: const Icon(Icons.undo_rounded),
        ),
        IconButton(
          tooltip: 'Importar temas',
          onPressed: () => _import(context),
          icon: const Icon(Icons.file_open_rounded),
        ),
        if (themes.files.shares)
          IconButton(
            tooltip: 'Compartir tema',
            onPressed: () => _share(context),
            icon: const Icon(Icons.share_rounded),
          )
        else
          IconButton(
            tooltip: 'Abrir carpeta de temas',
            onPressed: () => _reveal(context),
            icon: const Icon(Icons.folder_open_rounded),
          ),
      ],
    );
  }
}

/// Qué ha pasado al traer [asked] archivos.
String importNotice(List<String> added, int asked) => switch (added.length) {
  0 => asked == 1 ? 'Ese archivo no es un tema' : 'No hay ningún tema ahí',
  1 => '«${added.single}» añadido',
  final n => '$n temas añadidos',
};

/// El reproductor elegido y unas canciones, de verdad y en pequeño.
class _Preview extends StatefulWidget {
  const _Preview({required this.wide});

  final bool wide;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  List<Track> _tracks = const [];
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    Scope.of(context).library.library
        .tracks(filter: allTracks, sort: Sort.title, offset: 0, limit: 6)
        .then((found) {
          if (mounted) setState(() => _tracks = found);
        });
  }

  @override
  Widget build(BuildContext context) {
    final Scope(:player, :settings) = Scope.of(context);
    return ExcludeSemantics(
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: player,
          builder: (context, _) {
            final now = player.current;
            final screen = MediaQuery.sizeOf(context);
            final big = now == null
                ? null
                : ClipRRect(
                    borderRadius: round(widget.wide ? 28 : 20),
                    child: AspectRatio(
                      aspectRatio: screen.aspectRatio,
                      child: FittedBox(
                        child: SizedBox.fromSize(
                          size: screen,
                          child: SkinPreview(PlayerSkin.of(settings)),
                        ),
                      ),
                    ),
                  );
            // La que suena, la primera: es la que lleva el acento.
            final list = [
              ?now,
              for (final t in _tracks)
                if (t.id != now?.id) t,
            ];
            final rows = ClipRect(
              child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: double.infinity,
                child: Column(
                  children: [
                    for (final t in list.take(6))
                      SizedBox(
                        height: TrackSliver.heightOf(context),
                        child: TrackRow(
                          track: t,
                          current: t.id == now?.id,
                          onTap: () {},
                        ),
                      ),
                  ],
                ),
              ),
            );
            if (widget.wide) {
              return Column(
                children: [
                  if (big != null) Flexible(flex: 3, child: big),
                  const SizedBox(height: 16),
                  Expanded(flex: 2, child: rows),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (big != null) ...[big, const SizedBox(width: 12)],
                Expanded(child: rows),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Los apartados del editor.
enum _Tab {
  themes('Temas'),
  color('Color'),
  ground('Fondo'),
  type('Letra'),
  shape('Formas'),
  player('Reproductor');

  const _Tab(this.label);
  final String label;
}

class _Controls extends StatefulWidget {
  const _Controls();

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  _Tab _tab = _Tab.themes;

  static const _backgrounds = [
    Color(0xFF000000),
    Color(0xFF1B1D20),
    Color(0xFF0B1F17),
    Color(0xFF0A1A2F),
    Color(0xFF2B0F16),
    Color(0xFFFFFFFF),
    Color(0xFFE3EEF5),
    Color(0xFFE4EFE2),
  ];
  static const _accents = [
    Color(0xFFFF6B5C),
    Color(0xFFFFC64A),
    Color(0xFFC6F06A),
    Color(0xFF5CF2A0),
    Color(0xFF4CC9F0),
    Color(0xFF7AA2FF),
    Color(0xFFFF7AB8),
  ];

  static String _percent(double v) => '${(v * 100).round()} %';

  ThemeModel get _themes => Scope.of(context).themes;
  AppTheme get _theme => _themes.theme;
  void _use(AppTheme theme) => unawaited(_themes.use(theme));

  Future<void> _save() async {
    final themes = _themes;
    final name = await askName(
      context,
      title: 'Guardar tema',
      action: 'Guardar',
      initial: AppTheme.included.any((t) => t.name == themes.lastName)
          ? ''
          : themes.lastName,
    );
    if (name != null) await themes.save(name);
  }

  Future<void> _remove() async {
    final themes = _themes;
    final theme = themes.theme;
    final sure = await confirm(
      context,
      title: '¿Borrar «${theme.name}»?',
      detail: 'Se borra también su archivo. La app se queda como está.',
      action: 'Borrar',
    );
    if (!sure) return;
    try {
      await themes.remove(theme);
    } on FileSystemException {
      if (mounted) notice(context, 'No se pudo borrar su archivo');
    }
  }

  /// Enseña el color mientras se elige y, si se cancela, lo deja como estaba.
  Future<void> _custom(
    String title,
    Color initial,
    AppTheme Function(Color) apply,
  ) async {
    final themes = _themes;
    final before = themes.theme;
    final color = await showColorSheet(
      context,
      title: title,
      initial: initial,
      onChanged: (c) => themes.show(apply(c)),
    );
    color == null ? themes.show(before) : await themes.use(apply(color));
  }

  /// La app guarda su copia: la imagen elegida se puede borrar.
  Future<void> _pickImage() async {
    final Scope(:library, :data, :themes) = Scope.of(context);
    try {
      final bytes = await data.files.pickImage();
      if (bytes == null) return;
      final image = await library.library.storeWide(bytes: bytes);
      if (image != null) {
        await themes.use(
          themes.theme.copyWith(fill: Fill.image, image: () => image),
        );
      } else if (mounted) {
        notice(context, 'No se pudo leer esa imagen');
      }
    } on PlatformException catch (e) {
      if (mounted) notice(context, e.message ?? 'No se pudo abrir la imagen');
    }
  }

  Widget _slider(
    String label,
    double value,
    AppTheme Function(double) apply, {
    double min = 0,
    double max = 1,
    double step = .05,
    String Function(double) says = _percent,
  }) => _Slide(
    label: label,
    value: value,
    min: min,
    max: max,
    step: step,
    says: says,
    onChanged: (v) => _themes.show(apply(v)),
    onChangeEnd: (v) => _use(apply(v)),
  );

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        title: Text(label, style: Texts.row),
        value: value,
        onChanged: onChanged,
      );

  /// [theme] con [dye] de la carátula, o con el suyo.
  static AppTheme _dyed(AppTheme theme, Dye dye, {required bool on}) =>
      theme.copyWith(
        dyed: on ? {...theme.dyed, dye} : theme.dyed.difference({dye}),
        border: on && dye == Dye.line ? _seen(theme) : theme.border,
      );

  /// Elegir el color de los bordes cuando no hay los pone: si no, parecería que no hace nada.
  static double _seen(AppTheme theme) => theme.border == 0 ? 2 : theme.border;

  /// Un color que, sin elegirlo, calcula la app.
  Widget _tone(
    String label,
    Dye dye,
    Color? value,
    Color shown,
    AppTheme Function(Color?) apply, {
    String none = 'Automático',
  }) {
    AppTheme own(Color? c) => _dyed(apply(c), dye, on: false);
    final dyed = _theme.dyed.contains(dye);
    return _ToneRow(
      label: label,
      value: value,
      shown: shown,
      none: none,
      dyed: dyed,
      onTap: () => _custom(label, dyed ? shown : value ?? shown, own),
      onClear: () => _use(own(null)),
      onDye: () => _use(_dyed(_theme, dye, on: !dyed)),
    );
  }

  Widget _lineTone() {
    final theme = _theme;
    return _tone(
      'Color de los bordes',
      Dye.line,
      theme.line,
      Tones.line,
      (c) => theme.copyWith(
        line: () => c,
        border: c == null ? theme.border : _seen(theme),
      ),
      none: 'El del texto',
    );
  }

  List<Widget> get _themesTab {
    final themes = _themes;
    final theme = _theme;
    final all = [...AppTheme.included, ...themes.own];
    return [
      Padding(
        padding: const EdgeInsets.only(left: 24, right: 12),
        child: Wrap(
          runSpacing: 12,
          children: [
            for (final t in all)
              _ThemeTile(t, chosen: t == theme, onTap: () => themes.pick(t)),
          ],
        ),
      ),
      if (themes.own.contains(theme))
        _Padded(
          top: 4,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Tones.text,
              minimumSize: const Size(0, 48),
            ),
            onPressed: _remove,
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text('Borrar «${theme.name}»'),
          ),
        ),
      const GroupTitle('Día y noche'),
      _switch(
        'Un tema para cada momento, como el sistema',
        themes.auto,
        themes.setAuto,
      ),
      if (themes.auto)
        for (final dark in [false, true])
          _MomentRow(
            label: dark ? 'De noche' : 'De día',
            chosen: themes.slot(dark: dark),
            all: all,
            onChosen: (t) => themes.setSlot(t, dark: dark),
          ),
    ];
  }

  List<Widget> get _colorTab {
    final theme = _theme;
    AppTheme ground(Color c) =>
        _dyed(theme.copyWith(background: c), Dye.background, on: false);
    return [
      const GroupTitle('Color de fondo'),
      _Swatches(
        colors: _backgrounds,
        chosen: theme.dyed.contains(Dye.background) ? null : theme.background,
        // Claro u oscuro, como el que había.
        cover: () => _use(_dyed(theme, Dye.background, on: true)),
        onChosen: (c) => _use(ground(c)),
        onCustom: () => _custom('Color de fondo', theme.background, ground),
      ),
      const GroupTitle('Color de acento'),
      _Swatches(
        colors: _accents,
        chosen: theme.accent,
        cover: () => _use(theme.copyWith(accent: () => null)),
        onChosen: (c) => _use(theme.copyWith(accent: () => c)),
        onCustom: () => _custom(
          'Color de acento',
          theme.accent ?? _accents.first,
          (c) => theme.copyWith(accent: () => c),
        ),
      ),
      const GroupTitle('Lo demás'),
      _tone(
        'Texto',
        Dye.ink,
        theme.ink,
        Tones.text,
        (c) => theme.copyWith(ink: () => c),
      ),
      _tone(
        'Títulos y símbolos',
        Dye.titles,
        theme.titles,
        Tones.titles,
        (c) => theme.copyWith(titles: () => c),
      ),
      _tone(
        'Tarjetas',
        Dye.card,
        theme.card,
        Tones.surface,
        (c) => theme.copyWith(card: () => c),
      ),
      _tone(
        'Mini reproductor',
        Dye.mini,
        theme.mini,
        AppTheme.current.mini ?? Tones.surface,
        (c) => theme.copyWith(mini: () => c),
      ),
      _tone(
        'Mandos del reproductor',
        Dye.panel,
        theme.panel,
        AppTheme.current.panel ?? Tones.surface,
        (c) => theme.copyWith(panel: () => c),
        none: 'Sin tarjeta',
      ),
      _lineTone(),
      _switch(
        'Teñir las tarjetas con la carátula',
        theme.tint,
        (v) => _use(theme.copyWith(tint: v)),
      ),
    ];
  }

  List<Widget> get _groundTab {
    final theme = _theme;
    return [
      const GroupTitle('Detrás de las listas'),
      Choices(
        values: Fill.values,
        chosen: theme.fill,
        label: (f) => f.label,
        onChosen: (f) => f == Fill.image && theme.image == null
            ? _pickImage()
            : _use(theme.copyWith(fill: f)),
      ),
      if (theme.fill == Fill.gradient)
        _tone(
          'Color de abajo',
          Dye.second,
          theme.second,
          Tones.second,
          (c) => theme.copyWith(second: () => c),
        ),
      if (theme.fill == Fill.image)
        _Padded(
          top: 12,
          child: FilledButton(
            onPressed: _pickImage,
            child: const Text('Cambiar imagen'),
          ),
        ),
      if (theme.fill == Fill.cover || theme.fill == Fill.image)
        _slider(
          'Cuánto se ve',
          theme.fillSeen,
          (v) => theme.copyWith(fillSeen: v),
        ),
      const GroupTitle('Detrás del reproductor'),
      _slider(
        'Carátula borrosa',
        theme.backdrop,
        (v) => theme.copyWith(backdrop: v),
        says: (v) => v == 0 ? 'Liso' : _percent(v),
      ),
    ];
  }

  List<Widget> get _typeTab {
    final theme = _theme;
    return [
      const GroupTitle('Letra'),
      Choices(
        values: AppFont.values,
        chosen: theme.font,
        label: (f) => f.label,
        font: (f) => f.family,
        onChosen: (f) => _use(theme.copyWith(font: f)),
      ),
      const GroupTitle('Letra de los títulos'),
      Choices<AppFont?>(
        values: const [null, ...AppFont.values],
        chosen: theme.titleFont,
        label: (f) => f?.label ?? 'La misma',
        font: (f) => (f ?? theme.font).family,
        onChosen: (f) => _use(theme.copyWith(titleFont: () => f)),
      ),
      const GroupTitle('Tamaño'),
      _slider(
        'De todos los textos',
        theme.textSize,
        (v) => theme.copyWith(textSize: v),
        min: AppTheme.minText,
        max: AppTheme.maxText,
      ),
    ];
  }

  List<Widget> get _shapeTab {
    final theme = _theme;
    return [
      _slider(
        'Redondeo',
        theme.roundness,
        (v) => theme.copyWith(roundness: v),
        max: AppTheme.maxRoundness,
      ),
      _slider(
        'Bordes',
        theme.border,
        (v) => theme.copyWith(border: v),
        max: AppTheme.maxBorder,
        step: .5,
        says: (v) => v == 0 ? 'Sin bordes' : '${_short(v)} px',
      ),
      _lineTone(),
      const GroupTitle('Carátulas'),
      Choices(
        values: CoverShape.values,
        chosen: theme.coverShape,
        label: (s) => s.label,
        onChosen: (s) => _use(theme.copyWith(coverShape: s)),
      ),
      const GroupTitle('Listas'),
      Choices(
        values: Density.values,
        chosen: theme.density,
        label: (d) => d.label,
        onChosen: (d) => _use(theme.copyWith(density: d)),
      ),
      _slider(
        'Álbumes por fila',
        theme.columns.toDouble(),
        // Uno solo no cabe en la pantalla.
        (v) => theme.copyWith(columns: v < .5 ? 0 : max(2, v.round())),
        max: AppTheme.maxColumns,
        step: 1,
        says: (v) => v == 0 ? 'Automático' : '${v.round()}',
      ),
      const GroupTitle('Movimiento'),
      _slider(
        'Velocidad',
        theme.speed,
        (v) => theme.copyWith(speed: v),
        min: AppTheme.minSpeed,
        max: AppTheme.maxSpeed,
      ),
      _slider('Rebote', theme.bounce, (v) => theme.copyWith(bounce: v)),
    ];
  }

  List<Widget> get _playerTab {
    final theme = _theme;
    final settings = Scope.of(context).settings;
    return [
      const GroupTitle('Reproductor del tema'),
      Choices<String?>(
        values: [null, for (final s in PlayerSkin.all) s.id],
        chosen: PlayerSkin.named(theme.player)?.id,
        label: (id) => PlayerSkin.named(id)?.name ?? 'El que elija yo',
        onChosen: (id) =>
            unawaited(_themes.pick(theme.copyWith(player: () => id))),
      ),
      if (PlayerSkin.pinned(settings))
        _Padded(
          top: 12,
          child: Text(
            'Has fijado ${PlayerSkin.of(settings).name} para todos los temas. '
            'Se quita al elegir reproductor.',
            style: Texts.detail,
          ),
        ),
      const GroupTitle('Botón de reproducir'),
      Choices(
        values: PlayShape.values,
        chosen: theme.playShape,
        label: (s) => s.label,
        onChosen: (s) => _use(theme.copyWith(playShape: s)),
      ),
      _slider(
        'Grosor de la barra de avance',
        theme.barHeight,
        (v) => theme.copyWith(barHeight: v),
        min: AppTheme.minBar,
        max: AppTheme.maxBar,
        step: 1,
        says: (v) => '${v.round()} px',
      ),
      const GroupTitle('Qué se ve'),
      for (final part in Part.values)
        _switch(
          part.label,
          theme.shows(part),
          (on) => _use(
            theme.copyWith(
              hidden: on
                  ? theme.hidden.difference({part})
                  : {...theme.hidden, part},
            ),
          ),
        ),
      const GroupTitle('Mini reproductor'),
      Choices(
        values: BarShape.values,
        chosen: theme.miniShape,
        label: (s) => s.label,
        onChosen: (s) => _use(theme.copyWith(miniShape: s)),
      ),
      const GroupTitle('Barra de secciones del móvil'),
      Choices(
        values: BarShape.values,
        chosen: theme.sectionShape,
        label: (s) => s.label,
        onChosen: (s) => _use(theme.copyWith(sectionShape: s)),
      ),
      const _Padded(top: 16, child: Text('Nombres', style: Texts.row)),
      const SizedBox(height: 8),
      Choices(
        values: BarNames.values,
        chosen: theme.names,
        label: (n) => n.label,
        onChosen: (n) => _use(theme.copyWith(names: n)),
      ),
    ];
  }

  static String _short(double v) => v == v.roundToDouble()
      ? '${v.round()}'
      : v.toString().replaceFirst('.', ',');

  Widget _tabs() {
    const key = ValueKey('apartados');
    final all = [
      for (final tab in _Tab.values)
        _TabButton(
          tab.label,
          chosen: tab == _tab,
          onTap: () => setState(() => _tab = tab),
        ),
    ];
    // En el PC se ven todos: una fila que se desliza no va bien con el ratón.
    if (Platform.isWindows) {
      return Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(children: all),
        ),
      );
    }
    return SizedBox(
      height: 72 + MediaQuery.textScalerOf(context).scale(4),
      child: ListView(
        key: key,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: all,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _tabs(),
      if (!_themes.saved)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _save,
              child: const Text('Guardar tema'),
            ),
          ),
        ),
      Expanded(
        child: ListView(
          key: ValueKey(_tab),
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 24,
          ),
          children: switch (_tab) {
            _Tab.themes => _themesTab,
            _Tab.color => _colorTab,
            _Tab.ground => _groundTab,
            _Tab.type => _typeTab,
            _Tab.shape => _shapeTab,
            _Tab.player => _playerTab,
          },
        ),
      ),
    ],
  );
}

/// Un apartado: subrayado el que está abierto.
class _TabButton extends StatelessWidget {
  const _TabButton(this.label, {required this.chosen, required this.onTap});

  final String label;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: chosen,
    child: InkWell(
      onTap: onTap,
      borderRadius: round(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 3,
                  color: chosen ? Tones.text : Colors.transparent,
                ),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                label,
                style: Texts.row.copyWith(
                  color: chosen ? Tones.text : Tones.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// El color de una parte: tocar lo cambia, el disco lo saca de la carátula y la cruz lo devuelve
/// a la app.
class _ToneRow extends StatelessWidget {
  const _ToneRow({
    required this.label,
    required this.value,
    required this.shown,
    required this.none,
    required this.dyed,
    required this.onTap,
    required this.onClear,
    required this.onDye,
  });

  final String label;
  final Color? value;

  /// El que se ve ahora, sea elegido o calculado.
  final Color shown;
  final String none;

  /// Si sale de la carátula.
  final bool dyed;
  final VoidCallback onTap;
  final VoidCallback onClear;
  final VoidCallback onDye;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.only(left: 24, right: 16),
    title: Text(label, style: Texts.row),
    subtitle: Text(
      dyed
          ? 'De la carátula'
          : value == null
          ? none
          : AppTheme.hex(value!),
      style: Texts.detail,
    ),
    onTap: onTap,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '$label: de la carátula',
          onPressed: onDye,
          isSelected: dyed,
          style: dyed
              ? IconButton.styleFrom(
                  backgroundColor: Tones.text,
                  foregroundColor: Tones.background,
                )
              : null,
          icon: const Icon(Icons.album_rounded),
        ),
        if (value != null && !dyed)
          IconButton(
            tooltip: '$label: $none',
            onPressed: onClear,
            icon: const Icon(Icons.close_rounded),
          ),
        Container(
          width: 36,
          height: 36,
          margin: const EdgeInsets.only(left: 4, right: 8),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dyed ? shown : value ?? shown,
            border: Border.all(color: Tones.muted.withValues(alpha: .6)),
          ),
        ),
      ],
    ),
  );
}

/// El tema de día o el de noche, con todos para elegir.
class _MomentRow extends StatelessWidget {
  const _MomentRow({
    required this.label,
    required this.chosen,
    required this.all,
    required this.onChosen,
  });

  final String label;
  final AppTheme chosen;
  final List<AppTheme> all;
  final ValueChanged<AppTheme> onChosen;

  @override
  Widget build(BuildContext context) => PopupMenuButton<AppTheme>(
    tooltip: 'Elegir el tema ${label.toLowerCase()}',
    initialValue: chosen,
    color: Tones.surface,
    shape: cardShape(20),
    onSelected: onChosen,
    itemBuilder: (_) => [
      for (final t in all)
        PopupMenuItem(
          value: t,
          child: Text(t.name, style: Texts.row.copyWith(color: Tones.text)),
        ),
    ],
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      title: Text(label, style: Texts.row),
      subtitle: Text(
        chosen.name.isEmpty ? 'Sin guardar' : chosen.name,
        style: Texts.detail,
      ),
      trailing: Icon(Icons.unfold_more_rounded, color: Tones.muted),
    ),
  );
}

class _Padded extends StatelessWidget {
  const _Padded({required this.top, required this.child});

  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(24, top, 24, 0),
    child: Align(alignment: Alignment.centerLeft, child: child),
  );
}

/// Un tema en pequeño: su fondo, su letra, su acento y su redondeo.
class _ThemeTile extends StatelessWidget {
  const _ThemeTile(this.theme, {required this.chosen, required this.onTap});

  final AppTheme theme;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // El de los títulos, que son lo que más se ve, si en ese fondo se lee.
    final wanted = theme.titles ?? theme.ink;
    final text = wanted != null && Tones.contrast(wanted, theme.background) >= 3
        ? wanted
        : Tones.on(theme.background);
    final shape = BorderRadius.circular(20 * theme.roundness);
    return Semantics(
      button: true,
      selected: chosen,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: SizedBox(
            width: 88,
            child: Column(
              children: [
                Container(
                  height: 68,
                  decoration: BoxDecoration(
                    color: theme.fill == Fill.gradient
                        ? null
                        : theme.background,
                    gradient: theme.fill == Fill.gradient
                        ? LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              theme.background,
                              theme.second ?? theme.background,
                            ],
                          )
                        : null,
                    borderRadius: shape,
                    border: Border.all(
                      color: chosen
                          ? Tones.text
                          : Tones.muted.withValues(alpha: .4),
                      width: chosen ? 3 : 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ExcludeSemantics(
                        child: Text(
                          'Aa',
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: (theme.titleFont ?? theme.font).titles,
                            fontFamily: (theme.titleFont ?? theme.font).family,
                            color: text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      theme.accent == null || theme.dyed.isNotEmpty
                          ? Icon(Icons.album_rounded, size: 18, color: text)
                          : Icon(Icons.circle, size: 18, color: theme.accent),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  theme.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.detail.copyWith(
                    color: chosen ? Tones.text : null,
                    fontWeight: chosen ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Swatches extends StatelessWidget {
  const _Swatches({
    required this.colors,
    required this.chosen,
    required this.onChosen,
    required this.onCustom,
    this.cover,
  });

  final List<Color> colors;
  final Color? chosen;
  final ValueChanged<Color> onChosen;
  final VoidCallback onCustom;

  /// Si también puede salir de la carátula.
  final VoidCallback? cover;

  static const _side = 48.0;

  Widget _dot({
    required String label,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: color,
        shape: CircleBorder(
          side: BorderSide(color: Tones.muted.withValues(alpha: .4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: _side,
            child: selected
                ? Icon(Icons.check_rounded, color: Tones.on(color))
                : icon == null
                ? null
                : Icon(icon, color: Tones.on(color)),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final custom = chosen != null && !colors.contains(chosen);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          if (cover case final cover?)
            _Pill(
              label: 'De la carátula',
              icon: Icons.album_rounded,
              selected: chosen == null,
              onTap: cover,
            ),
          for (final c in colors)
            _dot(
              label: AppTheme.hex(c),
              color: c,
              selected: c == chosen,
              onTap: () => onChosen(c),
            ),
          _dot(
            label: 'Otro color',
            color: custom ? chosen! : Tones.surface,
            icon: Icons.colorize_rounded,
            selected: custom,
            onTap: onCustom,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Tones.background : Tones.text;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? Tones.text : Tones.surface,
        shape: StadiumBorder(
          side: BorderSide(color: Tones.muted.withValues(alpha: .4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 18, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(label, style: Texts.row.copyWith(color: color)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Slide extends StatelessWidget {
  const _Slide({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.says,
    required this.onChanged,
    required this.onChangeEnd,
    this.step = .05,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String Function(double) says;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  /// A saltos: así se puede volver justo a donde estaba.
  final double step;

  double _snap(double v) => (v / step).round() * step;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: Texts.row)),
            Text(says(value), style: Texts.detail),
          ],
        ),
        SliderTheme(
          data: const SliderThemeData(
            padding: EdgeInsets.symmetric(vertical: 8),
          ),
          child: Slider(
            value: value,
            min: min,
            max: max,
            inactiveColor: Tones.text.withValues(alpha: .24),
            semanticFormatterCallback: (v) => '$label, ${says(v)}',
            onChanged: (v) => onChanged(_snap(v)),
            onChangeEnd: (v) => onChangeEnd(_snap(v)),
          ),
        ),
      ],
    ),
  );
}
