import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../library/hidden_folders.dart';
import '../library/library_model.dart';
import '../library/lists_section.dart';
import '../library/sections.dart';
import '../player/mini_player.dart';
import '../player/now_playing.dart';
import '../player/player_sheet.dart';
import '../player/volume_controls.dart';
import '../src/rust/api/library.dart';
import '../theme/app_theme.dart';
import '../theme/ground.dart';
import '../theme/motion.dart';
import '../theme/theme_editor.dart' show importNotice;
import '../theme/theme_model.dart';
import '../theme/tones.dart';
import 'notice.dart';
import 'scope.dart';
import 'section_bar.dart';
import 'section_pages.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'version.dart';
import 'words.dart';

enum Section {
  songs('Canciones', Icons.music_note_rounded, SongsSection()),
  albums('Álbumes', Icons.album_rounded, AlbumsSection()),
  artists('Artistas', Icons.person_rounded, ArtistsSection()),
  lists('Listas', Icons.queue_music_rounded, ListsSection()),
  folders('Carpetas', Icons.folder_rounded, FoldersSection()),
  search('Buscar', Icons.search_rounded, SearchSection());

  const Section(this.label, this.icon, this.page);
  final String label;
  final IconData icon;
  final Widget page;

  /// Las de la barra del móvil. Buscar no cabe: está arriba, en cada pantalla.
  static const bar = [songs, albums, artists, lists, folders];

  static const _key = 'secciones';

  /// Las que quiere ver el usuario, en su orden.
  static List<Section> barOf(Settings settings) {
    final names = settings[_key]?.split(',') ?? const [];
    final seen = {
      for (final name in names) ...bar.where((s) => s.name == name),
    };
    return seen.isEmpty ? bar : [...seen];
  }

  static Future<void> keep(Settings settings, List<Section> seen) =>
      settings.set(_key, seen.map((s) => s.name).join(','));
}

/// Marco de la app: barra flotante en el móvil y lateral en ventanas anchas.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _section = ValueNotifier(
    Section.barOf(Scope.of(context).settings).first,
  );

  /// Por dónde va el dedo entre secciones.
  final _place = ValueNotifier(0.0);
  Scope? _scope;
  StreamSubscription<Track>? _failures;
  StreamSubscription<String>? _news;
  final _sheet = GlobalKey<PlayerSheetState>();

  /// Lleva la carátula de la lista a la cabecera del álbum.
  final _heroes = MaterialApp.createMaterialHeroController();

  /// Alto de lo que flota abajo, para que los avisos salgan encima.
  double _below = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scope != null) return;
    _scope = Scope.of(context);
    _scope!.settings.addListener(_keepVisible);
    unawaited(_listenThemes(_scope!.themes));
    _scope!.data.addListener(_onCut);
    _failures = _scope!.player.failed.listen((track) {
      if (!mounted) return;
      notice(context, 'No se pudo reproducir «${track.title}»', above: _below);
    });
    _news = _scope!.data.news.listen((text) {
      if (mounted) notice(context, text, above: _below);
    });
  }

  bool _toldCut = false;

  /// La app se cerró mientras guardaba: esa canción puede no sonar hasta terminarlo.
  void _onCut() {
    final data = _scope!.data;
    if (_toldCut || data.cut.isEmpty || !mounted) return;
    _toldCut = true;
    notice(
      context,
      'Se quedaron a medio guardar: ${songs(data.cut.length)}',
      above: _below,
      action: ('Terminar', () => unawaited(data.saveAll())),
    );
  }

  /// Los que llegan de otra app o se sueltan en la ventana.
  Future<void> _listenThemes(ThemeModel themes) async {
    // Con la carpeta ya leída no se importa dos veces el mismo.
    await themes.sync();
    await themes.files.listen((texts) async {
      final added = await themes.import(texts);
      if (!mounted) return;
      // Con Ajustes o el tema abiertos no hay nada flotando abajo.
      final seen = ModalRoute.of(context)?.isCurrent ?? true;
      notice(
        context,
        importNotice(added, texts.length),
        above: seen ? _below : null,
      );
    });
  }

  /// Si se oculta la que está abierta, se pasa a la primera.
  void _keepVisible() {
    final seen = Section.barOf(_scope!.settings);
    if (_section.value == Section.search || seen.contains(_section.value)) {
      return;
    }
    _go(seen.first);
  }

  void _go(Section section) {
    _sheet.currentState?.close();
    _navigator.currentState?.popUntil((r) => r.isFirst);
    _section.value = section;
  }

  @override
  void dispose() {
    unawaited(_failures?.cancel());
    _scope?.settings.removeListener(_keepVisible);
    _scope?.data.removeListener(_onCut);
    unawaited(_news?.cancel());
    _section.dispose();
    _place.dispose();
    _heroes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope!;
    final player = scope.player;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): player.toggle,
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            player.next,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            player.previous,
        // En el móvil ya están sus botones.
        if (scope.volume.own) ...{
          const SingleActivator(
            LogicalKeyboardKey.arrowUp,
            control: true,
          ): () =>
              scope.volume.step(volumeStep),
          const SingleActivator(
            LogicalKeyboardKey.arrowDown,
            control: true,
          ): () =>
              scope.volume.step(-volumeStep),
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _go(Section.search),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _sheet.currentState?.close(),
      },
      child: Focus(autofocus: true, child: _frame(scope)),
    );
  }

  Widget _frame(Scope scope) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Ground(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            scope.library,
            scope.player,
            scope.settings,
            _section,
          ]),
          builder: (context, _) {
            final model = scope.library;
            if (model.count == 0) return _Empty(model);
            final media = MediaQuery.of(context);
            final wide = isWide(context);
            final playing = scope.player.current != null;
            // Con sitio de sobra, lo que suena va en un panel fijo.
            final panel =
                playing && media.size.width >= 1100 && media.size.height >= 480;
            final below = playing && !panel
                ? _miniBottom(wide: wide) + MiniPlayer.height
                : wide
                ? 0.0
                : SectionBar.room;
            _below = media.padding.bottom + below;
            final content = Stack(
              children: [
                MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(
                      bottom: media.padding.bottom + below,
                    ),
                  ),
                  child: NavigatorPopHandler(
                    onPopWithResult: (_) {
                      // Primero se recoge el reproductor.
                      if (_sheet.currentState?.covering ?? false) return;
                      _navigator.currentState?.maybePop();
                    },
                    child: HeroControllerScope(
                      controller: _heroes,
                      child: Navigator(
                        key: _navigator,
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (context) => Ground(
                            // Con el ancho de ahora: la ventana cambia de tamaño y esta página se queda.
                            left: isWide(context) ? sideWidth : 0,
                            child: ListenableBuilder(
                              listenable: Listenable.merge([
                                _section,
                                scope.settings,
                              ]),
                              builder: (context, _) => _root(context, scope),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: _below + 8,
                  child: Center(child: _ScanNotice(model)),
                ),
                if (!wide)
                  Positioned(
                    left: SectionBar.gap,
                    right: SectionBar.gap,
                    bottom: SectionBar.gap == 0
                        ? 0
                        : media.padding.bottom + SectionBar.gap,
                    child: SectionBar(
                      sections: Section.barOf(scope.settings),
                      selected: _section.value,
                      place: _place,
                      onSelect: _go,
                    ),
                  ),
              ],
            );
            final side = NowPanel.coverSide(media.size.height);
            return Stack(
              children: [
                Row(
                  children: [
                    if (wide)
                      _Side(
                        sections: [
                          ...Section.barOf(scope.settings),
                          Section.search,
                        ],
                        selected: _section.value,
                        onSelect: _go,
                      ),
                    Expanded(key: const ValueKey('contenido'), child: content),
                    if (panel)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, _gap, _gap, _gap),
                        child: SizedBox(
                          width: NowPanel.width,
                          child: NowPanel(
                            cover: side,
                            onExpand: () => _sheet.currentState?.open(),
                          ),
                        ),
                      ),
                  ],
                ),
                Positioned.fill(
                  child: PlayerSheet(
                    key: _sheet,
                    origin: panel
                        ? _panelOrigin(media.size, side)
                        : _miniOrigin(media, wide: wide),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// En el móvil las secciones se deslizan; en ventana ancha se cambian desde el lateral.
  Widget _root(BuildContext context, Scope scope) {
    final section = _section.value;
    final one = TweenAnimationBuilder(
      key: ValueKey(section),
      tween: Tween(begin: 0.0, end: 1.0),
      duration: Motion.of(context, Motion.quick),
      builder: (_, seen, page) => Opacity(opacity: seen, child: page),
      child: section.page,
    );
    if (isWide(context)) return one;
    final search = section == Section.search;
    return Stack(
      children: [
        Offstage(
          offstage: search,
          child: SectionPages(
            sections: Section.barOf(scope.settings),
            selected: section,
            onSelect: (s) => _section.value = s,
            onMove: (page) => _place.value = page,
          ),
        ),
        if (search) one,
      ],
    );
  }

  static const _gap = 12.0;

  static SheetOrigin _panelOrigin(Size size, double cover) {
    final card = Rect.fromLTRB(
      size.width - _gap - NowPanel.width,
      _gap,
      size.width - _gap,
      size.height - _gap,
    );
    return SheetOrigin(
      card: card,
      cover: Rect.fromLTWH(
        card.center.dx - cover / 2,
        card.top + 20,
        cover,
        cover,
      ),
      radius: curved(32),
      mini: false,
    );
  }

  /// Del borde de abajo al mini reproductor, sin contar el hueco del sistema.
  static double _miniBottom({required bool wide}) {
    final full = AppTheme.current.miniShape == BarShape.full;
    if (wide) return full ? 0 : _gap;
    // Los dos de lado a lado van pegados.
    return SectionBar.room + (full && SectionBar.gap == 0 ? 0 : 8);
  }

  static SheetOrigin _miniOrigin(MediaQueryData media, {required bool wide}) {
    final left = wide ? sideWidth : 0.0;
    final room = media.size.width - left;
    final width = AppTheme.current.miniShape == BarShape.full
        ? room
        : min(room - _gap * 2, 720.0);
    final card = Rect.fromLTWH(
      left + (room - width) / 2,
      media.size.height -
          media.padding.bottom -
          _miniBottom(wide: wide) -
          MiniPlayer.height,
      width,
      MiniPlayer.height,
    );
    return SheetOrigin(
      card: card,
      cover: MiniPlayer.cover.shift(card.topLeft),
      radius: MiniPlayer.radius,
      mini: true,
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({
    required this.sections,
    required this.selected,
    required this.onSelect,
  });

  final List<Section> sections;
  final Section selected;
  final ValueChanged<Section> onSelect;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      width: sideWidth,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 24, 0, 24),
        children: [
          for (final s in sections)
            _item(s.icon, s.label, chosen: s == selected, () => onSelect(s)),
          const SizedBox(height: 24),
          _item(
            Icons.settings_rounded,
            'Ajustes',
            chosen: false,
            () => showSettings(context),
          ),
        ],
      ),
    ),
  );

  static Widget _item(
    IconData icon,
    String label,
    VoidCallback onTap, {
    required bool chosen,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Semantics(
      selected: chosen,
      button: true,
      child: Material(
        color: chosen ? Tones.surface : Colors.transparent,
        shape: chosen ? cardShape(20) : null,
        borderRadius: chosen ? null : round(20),
        child: InkWell(
          borderRadius: round(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(icon, color: chosen ? Tones.titles : Tones.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Texts.row.copyWith(
                      color: chosen ? Tones.titles : Tones.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Avance del escaneo o su error. Si no hay nada nuevo que leer, no aparece.
class _ScanNotice extends StatelessWidget {
  const _ScanNotice(this.model);

  final LibraryModel model;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: model.progress,
    builder: (_, progress, _) {
      final text = switch ((model.error, progress)) {
        (final error?, _) => 'No se pudo actualizar la biblioteca: $error',
        (_, (:final done, :final total)) when total > 0 =>
          'Leyendo ${number(done)} de ${number(total)}',
        _ => null,
      };
      if (text == null) return const SizedBox();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Tones.surface,
            borderRadius: round(20),
            border: edgeLine == BorderSide.none
                ? null
                : Border.fromBorderSide(edgeLine),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(text, style: Texts.detail.copyWith(color: Tones.text)),
          ),
        ),
      );
    },
  );
}

/// Sin canciones: qué falta y el botón que lo arregla.
class _Empty extends StatelessWidget {
  const _Empty(this.model);

  final LibraryModel model;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: model.progress,
    builder: (context, progress, _) {
      final picks = !Platform.isAndroid;
      final (title, detail, button, action) = switch (model) {
        LibraryModel(:final error?) => (
          'No se pudo leer tu música',
          '$error',
          'Reintentar',
          model.rescan,
        ),
        LibraryModel(status: LibraryStatus.needsPermission) => (
          'Falta el permiso de música',
          'Si no aparece la pregunta, actívalo en Ajustes > Aplicaciones > '
              '$appName > Permisos.',
          'Dar permiso',
          model.rescan,
        ),
        LibraryModel(status: LibraryStatus.needsFolder) => (
          '¿Dónde tienes tu música?',
          'Se leen también las subcarpetas. Tus archivos solo cambian si '
              'corriges sus datos.',
          'Elegir carpeta',
          () => pickFolder(model),
        ),
        _ when progress != null => (
          'Leyendo tu música',
          progress.total == 0
              ? ''
              : '${number(progress.done)} de ${number(progress.total)}',
          null,
          null,
        ),
        LibraryModel(status: LibraryStatus.ready, :final hidden)
            when hidden.isNotEmpty =>
          (
            'No hay canciones a la vista',
            'Tienes ${folders(hidden.length)} sin mostrar.',
            'Ver carpetas ocultas',
            () => showHidden(context),
          ),
        LibraryModel(status: LibraryStatus.ready) => (
          'No hay canciones',
          picks
              ? 'No se encontró música en ${model.roots.join(', ')}.'
              : 'Copia música al móvil y vuelve a buscar.',
          picks ? 'Elegir otra carpeta' : 'Buscar de nuevo',
          picks ? () => pickFolder(model) : model.rescan,
        ),
        _ => ('', '', null, null),
      };
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Texts.title),
                  const SizedBox(height: 8),
                  Text(detail, style: Texts.row.copyWith(color: Tones.muted)),
                  if (button != null) ...[
                    const SizedBox(height: 24),
                    FilledButton(onPressed: action, child: Text(button)),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
