import 'dart:async';
import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:file_selector_windows/file_selector_windows.dart';
import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../data/edit_page.dart';
import '../data/library_data_page.dart';
import '../data/review_page.dart';
import '../src/rust/api/library.dart';
import '../theme/app_theme.dart';
import '../theme/ground.dart';
import '../theme/tones.dart';
import 'cover.dart';
import 'hidden_folders.dart';
import 'library_model.dart';
import 'track_list.dart';
import 'tracks_menu.dart';
import 'tracks_page.dart';

/// Margen lateral de todas las pantallas.
const edge = 16.0;

/// El ancho de la barra lateral.
const sideWidth = 200.0;

/// Con sitio para la barra lateral.
bool isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 840;

/// Página que se desplaza entera, con sitio abajo para la barra flotante.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.id, required this.slivers});

  /// Para volver al mismo punto de la lista.
  final String id;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) => Scrollbar(
    interactive: true,
    child: CrispScrollView(
      key: PageStorageKey(id),
      primary: true,
      slivers: [
        ...slivers,
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
        ),
      ],
    ),
  );
}

/// Título de la pantalla. Al bajar se encoge, pero se queda arriba con sus botones.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key, this.detail, this.actions = const []});

  final String text;
  final String? detail;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SliverPersistentHeader(
    pinned: true,
    delegate: _TitleBar(
      title: this,
      top: MediaQuery.paddingOf(context).top,
      scaler: MediaQuery.textScalerOf(context),
      // En ventana ancha, buscar está en el lateral.
      search: !isWide(context),
    ),
  );
}

class _TitleBar extends SliverPersistentHeaderDelegate {
  const _TitleBar({
    required this.title,
    required this.top,
    required this.scaler,
    required this.search,
  });

  static const _small = 22.0;

  final PageTitle title;
  final double top;
  final TextScaler scaler;
  final bool search;

  double _line(TextStyle style, [double? size]) =>
      scaler.scale(size ?? style.fontSize!) * style.height!;

  @override
  double get minExtent => top + 16 + max(48, _line(Texts.title, _small) + 2);

  @override
  double get maxExtent =>
      top +
      40 +
      max(
        48,
        _line(Texts.title) +
            (title.detail == null ? 0 : _line(Texts.detail)) +
            2,
      );

  @override
  bool shouldRebuild(_TitleBar old) => true;

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) {
    final t = (shrink / (maxExtent - minExtent)).clamp(0.0, 1.0);
    return ColoredBox(
      color: Tones.background,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          edge + 8,
          top,
          edge + 8,
          lerpDouble(16, 8, t)!,
        ),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      // Con letra muy grande encoge, en lugar de partir la palabra.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          title.text,
                          style: Texts.title.copyWith(
                            fontSize: lerpDouble(
                              Texts.title.fontSize,
                              _small,
                              t,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (title.detail case final detail? when t < 1)
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topLeft,
                          heightFactor: 1 - t,
                          child: Opacity(
                            opacity: 1 - t,
                            child: Text(
                              detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Texts.detail,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ...title.actions,
              if (search) ...[
                IconButton(
                  tooltip: 'Ajustes',
                  onPressed: () => showSettings(context),
                  icon: const Icon(Icons.settings_rounded),
                ),
                IconButton(
                  tooltip: 'Buscar',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Ground(child: SearchSection()),
                    ),
                  ),
                  icon: const Icon(Icons.search_rounded),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pide [load] al abrirse y cada vez que cambia la biblioteca, sin parpadear entre medias.
class Loaded<T> extends StatefulWidget {
  const Loaded({
    super.key,
    required this.load,
    required this.builder,
    this.initial,
    this.also,
  });

  /// Lo que se ve hasta que llega.
  final T? initial;

  /// Otra cosa que obliga a pedirlo de nuevo.
  final Listenable? also;
  final Future<T> Function(Library) load;
  final Widget Function(BuildContext, T) builder;

  @override
  State<Loaded<T>> createState() => _LoadedState<T>();
}

class _LoadedState<T> extends State<Loaded<T>> {
  LibraryModel? _model;
  Future<T>? _data;
  int? _revision;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_model != null) return;
    _model = Scope.of(context).library..addListener(_reload);
    widget.also?.addListener(_load);
    _reload();
  }

  void _reload() {
    if (_revision == _model!.revision) return;
    _revision = _model!.revision;
    _load();
  }

  void _load() {
    final data = widget.load(_model!.library);
    setState(() {
      _data = data;
    });
  }

  @override
  void dispose() {
    _model?.removeListener(_reload);
    widget.also?.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _data,
    initialData: widget.initial,
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(:final error?) => Center(
        child: Text('No se pudo leer la biblioteca: $error'),
      ),
      AsyncSnapshot(:final data?) => widget.builder(context, data),
      _ => const SizedBox(),
    },
  );
}

class SongsSection extends StatefulWidget {
  const SongsSection({super.key});

  @override
  State<SongsSection> createState() => _SongsSectionState();
}

class _SongsSectionState extends State<SongsSection> {
  Sort _sort = Sort.title;

  static const _names = {
    Sort.title: 'Título',
    Sort.artist: 'Artista',
    Sort.album: 'Álbum',
    Sort.recentlyAdded: 'Recién añadidas',
  };

  @override
  Widget build(BuildContext context) => TracksBody(
    // Otro orden empieza desde arriba.
    key: ValueKey(_sort),
    id: 'canciones-${_sort.name}',
    filter: allTracks,
    sort: _sort,
    header: (count) => PageTitle(
      'Canciones',
      detail: count == null
          ? ''
          : joined([number(count), 'por ${_names[_sort]!.toLowerCase()}']),
      actions: [
        IconButton(
          tooltip: 'Reproducir en aleatorio',
          onPressed: () async {
            final Scope(library: model, :player) = Scope.of(context);
            final all = await model.library.tracks(
              filter: allTracks,
              sort: _sort,
              offset: 0,
              limit: model.count,
            );
            if (!player.queue.shuffled) await player.toggleShuffle();
            await player.play(all);
          },
          icon: const Icon(Icons.shuffle_rounded),
        ),
        PopupMenuButton<Sort>(
          tooltip: 'Ordenar',
          initialValue: _sort,
          color: Tones.surface,
          shape: RoundedRectangleBorder(borderRadius: round(20)),
          onSelected: (s) => setState(() => _sort = s),
          itemBuilder: (_) => [
            for (final MapEntry(:key, :value) in _names.entries)
              PopupMenuItem(value: key, child: Text(value)),
          ],
          icon: const Icon(Icons.sort_rounded),
          iconColor: Tones.text,
        ),
      ],
    ),
  );
}

class AlbumsSection extends StatelessWidget {
  const AlbumsSection({super.key});

  @override
  Widget build(BuildContext context) => Loaded(
    load: (l) => l.albums(),
    builder: (context, albums) => LibraryPage(
      id: 'albumes',
      slivers: [
        PageTitle('Álbumes', detail: number(albums.length)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: edge + 8),
          sliver: SliverLayoutBuilder(
            builder: (context, box) {
              final AppTheme(:density, columns: asked) = AppTheme.current;
              // En una ventana ancha caben en proporción más de los que se piden para el móvil.
              final columns = asked == 0
                  ? (box.crossAxisExtent / density.album).ceil().clamp(2, 12)
                  : max(asked, (asked * box.crossAxisExtent / 520).round());
              final gaps = 16.0 * (columns - 1);
              // Con medio píxel de más, el borde de cada carátula se vería borroso. Lo que
              // sobra, menos de un píxel por álbum, se queda a la derecha.
              final ratio = MediaQuery.devicePixelRatioOf(context);
              final side =
                  ((box.crossAxisExtent - gaps) / columns * ratio + .001)
                      .floorToDouble() /
                  ratio;
              // Alto del texto con la letra que tenga puesta el usuario.
              final text = MediaQuery.textScalerOf(context).scale(1) * 40 + 12;
              return SliverPadding(
                padding: EdgeInsets.only(
                  right: max(0, box.crossAxisExtent - gaps - side * columns),
                ),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    mainAxisExtent: whole(context, side + text),
                  ),
                  itemCount: albums.length,
                  itemBuilder: (context, i) => _AlbumTile(albums[i]),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile(this.album);

  final Album album;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: round(28),
    onTap: () => openTracks(
      context,
      title: album.title,
      detail: joined([album.artist, album.year?.toString()]),
      filter: Filter(kind: FilterKind.album, value: album.key),
      sort: Sort.album,
      cover: album.cover,
      color: album.color,
      numbered: true,
      options: dataOptions(
        Filter(kind: FilterKind.album, value: album.key),
        album.title,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Hero(
          tag: heroOf(Filter(kind: FilterKind.album, value: album.key)),
          child: Cover(album.cover, radius: coverCorner(28)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Text(
            album.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Texts.row,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            album.artist.isEmpty ? 'Varios artistas' : album.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Texts.detail,
          ),
        ),
      ],
    ),
  );
}

/// Buscar o cambiar los datos de todo lo que hay bajo una cabecera.
List<HeaderOption> dataOptions(Filter filter, String title) {
  Future<List<Track>> tracks(BuildContext page) async {
    final library = Scope.of(page).library.library;
    return library.tracks(
      filter: filter,
      sort: Sort.album,
      offset: 0,
      limit: await library.count(filter: filter),
    );
  }

  // La cabecera es de antes del cambio, y ahora puede llamarse de otra forma.
  Future<void> change(
    BuildContext page,
    Future<bool> Function(List<Track>) show,
  ) async {
    final all = await tracks(page);
    if (page.mounted && await show(all) && page.mounted) Navigator.pop(page);
  }

  final album = filter.kind == FilterKind.album;
  return [
    if (album)
      (
        icon: Icons.manage_search_rounded,
        label: 'Completar datos del álbum',
        onTap: (page) => change(page, (all) => showReview(page, all)),
      )
    else
      (
        icon: Icons.manage_search_rounded,
        label: 'Buscar los datos que faltan',
        onTap: (page) async {
          final data = Scope.of(page).data;
          final all = await tracks(page);
          unawaited(data.searchIn([for (final t in all) t.id]));
          if (page.mounted) await showLibraryData(page);
        },
      ),
    (
      icon: Icons.edit_rounded,
      label: album ? 'Editar datos del álbum' : 'Editar datos de todas',
      onTap: (page) => change(page, (all) => showEdit(page, all, title: title)),
    ),
  ];
}

class ArtistsSection extends StatelessWidget {
  const ArtistsSection({super.key});

  @override
  Widget build(BuildContext context) => Loaded(
    load: (l) => l.artists(),
    builder: (context, artists) => LibraryPage(
      id: 'artistas',
      slivers: [
        PageTitle('Artistas', detail: number(artists.length)),
        GroupSliver(
          count: artists.length,
          builder: (context, i) {
            final artist = artists[i];
            final detail = joined([
              if (artist.albums > 0) albums(artist.albums),
              songs(artist.tracks),
            ]);
            return GroupRow(
              cover: artist.cover,
              title: artist.name,
              detail: detail,
              onTap: () => openTracks(
                context,
                title: artist.name,
                detail: detail,
                filter: Filter(kind: FilterKind.artist, value: artist.name),
                sort: Sort.album,
                cover: artist.cover,
                color: artist.color,
                options: dataOptions(
                  Filter(kind: FilterKind.artist, value: artist.name),
                  artist.name,
                ),
              ),
            );
          },
        ),
      ],
    ),
  );
}

class FoldersSection extends StatelessWidget {
  const FoldersSection({super.key});

  @override
  Widget build(BuildContext context) => Loaded(
    load: (l) => l.folders(),
    builder: (context, folders) {
      final model = Scope.of(context).library;
      return LibraryPage(
        id: 'carpetas',
        slivers: [
          PageTitle(
            'Carpetas',
            detail: number(folders.length),
            actions: [
              IconButton(
                tooltip: 'Buscar cambios',
                onPressed: model.rescan,
                icon: const Icon(Icons.refresh_rounded),
              ),
              if (model.hidden.isNotEmpty)
                IconButton(
                  tooltip: 'Carpetas ocultas',
                  onPressed: () => showHidden(context),
                  icon: const Icon(Icons.visibility_off_rounded),
                ),
              if (model.roots.isNotEmpty)
                IconButton(
                  tooltip: 'Añadir carpeta',
                  onPressed: () => pickFolder(model),
                  icon: const Icon(Icons.create_new_folder_rounded),
                ),
            ],
          ),
          if (model.roots.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(edge + 8, 0, edge + 8, 16),
              sliver: SliverToBoxAdapter(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final root in model.roots)
                      InputChip(
                        label: Text(root),
                        labelStyle: Texts.detail.copyWith(color: Tones.text),
                        backgroundColor: Tones.surface,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        deleteIcon: const Icon(Icons.close_rounded, size: 18),
                        deleteButtonTooltipMessage: 'Quitar de la biblioteca',
                        onDeleted: () => model.removeFolder(root),
                      ),
                  ],
                ),
              ),
            ),
          GroupSliver(
            count: folders.length,
            builder: (context, i) {
              final folder = folders[i];
              final (name, parent) = splitPath(folder.path);
              final filter = Filter(
                kind: FilterKind.folder,
                value: folder.path,
              );
              return GroupRow(
                cover: folder.cover,
                title: name,
                detail: joined([splitPath(parent).$1, songs(folder.tracks)]),
                onMenu: () => showTracksMenu(
                  context,
                  title: name,
                  tracks: () => model.library.tracks(
                    filter: filter,
                    sort: Sort.album,
                    offset: 0,
                    limit: folder.tracks,
                  ),
                  extra: [
                    (
                      icon: Icons.visibility_off_rounded,
                      label: 'Ocultar carpeta',
                      onTap: () => hideFolder(context, folder),
                    ),
                  ],
                ),
                onTap: () => openTracks(
                  context,
                  title: name,
                  detail: songs(folder.tracks),
                  filter: filter,
                  sort: Sort.album,
                  cover: folder.cover,
                  color: folder.color,
                  options: [
                    ...dataOptions(filter, name),
                    (
                      icon: Icons.visibility_off_rounded,
                      label: 'Ocultar carpeta',
                      onTap: (page) async {
                        if (await hideFolder(page, folder) && page.mounted) {
                          Navigator.pop(page);
                        }
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      );
    },
  );
}

Future<void> pickFolder(LibraryModel model) async {
  final path = await FileSelectorWindows().getDirectoryPath(
    confirmButtonText: 'Usar esta carpeta',
  );
  if (path != null) await model.addFolder(path);
}

/// `C:\Música\Rock\` → (`Rock`, `C:\Música`).
(String, String) splitPath(String path) {
  final bare = path.replaceFirst(RegExp(r'[\\/]+$'), '');
  final cut = bare.lastIndexOf(RegExp(r'[\\/]'));
  return cut < 0
      ? (bare, '')
      : (bare.substring(cut + 1), bare.substring(0, cut));
}

class GroupSliver extends StatelessWidget {
  const GroupSliver({super.key, required this.count, required this.builder});

  final int count;
  final IndexedWidgetBuilder builder;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: edge),
    sliver: SliverFixedExtentList.builder(
      // Con letra muy grande crece, en lugar de cortar el texto.
      itemExtent: TrackSliver.grown(context, AppTheme.current.density.group),
      itemCount: count,
      itemBuilder: builder,
    ),
  );
}

class GroupRow extends StatelessWidget {
  const GroupRow({
    super.key,
    required this.cover,
    required this.title,
    required this.detail,
    required this.onTap,
    this.onMenu,
    this.icon = Icons.music_note_rounded,
    this.mark,
  });

  final String? cover;
  final String title;
  final String detail;
  final VoidCallback onTap;
  final VoidCallback? onMenu;

  /// Lo que se ve si no hay carátula.
  final IconData icon;

  /// Un símbolo que siempre se ve, sobre la carátula.
  final IconData? mark;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: round(20),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Cover(
            cover,
            size: AppTheme.current.density.group - 16,
            radius: coverCorner(18, AppTheme.current.density.group - 16),
            icon: icon,
            mark: mark,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.row,
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.detail,
                ),
              ],
            ),
          ),
          if (onMenu != null)
            IconButton(
              tooltip: 'Más opciones',
              onPressed: onMenu,
              color: Tones.muted,
              icon: const Icon(Icons.more_vert_rounded),
            ),
        ],
      ),
    ),
  );
}

class SearchSection extends StatefulWidget {
  const SearchSection({super.key});

  @override
  State<SearchSection> createState() => _SearchSectionState();
}

class _SearchSectionState extends State<SearchSection> {
  static const _limit = 200;

  final _text = TextEditingController();
  List<Track> _found = const [];
  String _shown = '';

  Future<void> _search(String text) async {
    final query = text.trim();
    final found = query.isEmpty
        ? const <Track>[]
        : await Scope.of(context).library.library
              .search(text: query, limit: _limit);
    // Solo vale la respuesta a lo último que se escribió.
    if (!mounted || query != _text.text.trim()) return;
    setState(() {
      _found = found;
      _shown = query;
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LibraryPage(
    id: 'buscar',
    slivers: [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          edge,
          MediaQuery.paddingOf(context).top + 24,
          edge,
          16,
        ),
        sliver: SliverToBoxAdapter(
          child: TextField(
            controller: _text,
            autofocus: true,
            onChanged: _search,
            style: Texts.row,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Canción, artista o álbum',
              hintStyle: Texts.row.copyWith(color: Tones.muted),
              prefixIcon: Navigator.of(context).canPop()
                  ? const BackButton()
                  : const Icon(Icons.search_rounded),
              filled: true,
              fillColor: Tones.surface,
              contentPadding: const EdgeInsets.all(16),
              border: OutlineInputBorder(
                borderRadius: round(28),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),
      if (_shown.isNotEmpty && _found.isEmpty)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: edge + 8),
          sliver: SliverToBoxAdapter(
            child: Text('Nada con «$_shown»', style: Texts.detail),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: edge),
        sliver: TrackSliver(
          count: _found.length,
          at: (i) => _found[i],
          all: () async => _found,
        ),
      ),
    ],
  );
}
