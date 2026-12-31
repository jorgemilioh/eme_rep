import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import '../theme/ground.dart';
import '../theme/tones.dart';
import 'cover.dart';
import 'library_model.dart';
import 'sections.dart';
import 'track_list.dart';
import 'tracks_menu.dart';

/// Canciones de un filtro bajo la cabecera que se quiera.
class TracksBody extends StatefulWidget {
  const TracksBody({
    super.key,
    required this.id,
    required this.filter,
    required this.sort,
    required this.header,
    this.numbered = false,
    this.playlist,
  });

  final String id;
  final Filter filter;
  final Sort sort;

  /// Recibe cuántas hay, o `null` si aún no se sabe.
  final Widget Function(int? count) header;
  final bool numbered;
  final int? playlist;

  @override
  State<TracksBody> createState() => _TracksBodyState();
}

class _TracksBodyState extends State<TracksBody> {
  LibraryModel? _model;
  int? _revision;
  TrackPages? _pages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_model != null) return;
    _model = Scope.of(context).library..addListener(_reload);
    _reload();
  }

  void _reload() {
    if (_revision == _model!.revision) return;
    _revision = _model!.revision;
    final fresh = TrackPages(_model!.library, widget.filter, widget.sort);
    // La lista anterior sigue a la vista hasta que llega la nueva.
    void swap() {
      if (fresh.count == null) return;
      fresh.removeListener(swap);
      if (!mounted || _revision != _model!.revision) {
        // Mientras está avisando no se puede cerrar.
        return scheduleMicrotask(fresh.dispose);
      }
      final old = _pages;
      setState(() {
        _pages = fresh;
      });
      old?.dispose();
    }

    fresh.addListener(swap);
  }

  @override
  void dispose() {
    _model?.removeListener(_reload);
    _pages?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    if (pages == null) return const SizedBox();
    return ListenableBuilder(
      listenable: pages,
      builder: (context, _) => LibraryPage(
        id: widget.id,
        slivers: [
          widget.header(pages.count),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: edge),
            sliver: TrackSliver.pages(
              pages,
              numbered: widget.numbered,
              playlist: widget.playlist,
            ),
          ),
        ],
      ),
    );
  }
}

/// Opción del menú de la cabecera.
typedef HeaderOption = ({
  IconData icon,
  String label,
  void Function(BuildContext) onTap,
});

/// Une la carátula de la lista con la de la cabecera al abrirla.
Object heroOf(Filter filter) => (filter.kind, filter.value);

void openTracks(
  BuildContext context, {
  required String title,
  String? detail,
  required Filter filter,
  required Sort sort,
  required String? cover,
  required int? color,
  bool numbered = false,
  int? playlist,
  IconData? mark,
  List<HeaderOption> options = const [],
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (context) => Ground(
      left: isWide(context) ? sideWidth : 0,
      child: TracksBody(
        id: '${filter.kind.name}-${filter.value}',
        filter: filter,
        sort: sort,
        numbered: numbered,
        playlist: playlist,
        header: (count) => _faced(
          filter,
          Face(cover: cover, color: color, fixed: false),
          (face, own) => _Header(
            title: title,
            detail: detail ?? (count == null ? '' : songs(count)),
            cover: face.cover,
            color: face.color,
            mark: mark,
            options: [...own, ...options],
            list: listOf(filter),
            hero: heroOf(filter),
            tracks: (context) async {
              final library = Scope.of(context).library.library;
              return library.tracks(
                filter: filter,
                sort: sort,
                offset: 0,
                limit: await library.count(filter: filter),
              );
            },
          ),
        ),
      ),
    ),
  ),
);

/// Las listas cambian de portada según se escuchan, y se les puede poner una.
Widget _faced(
  Filter filter,
  Face known,
  Widget Function(Face face, List<HeaderOption> own) header,
) {
  final list = listOf(filter);
  if (list == null) return header(known, const []);
  return Builder(
    builder: (context) => Loaded(
      initial: known,
      also: Scope.of(context).player.faces,
      load: (l) => l.listFace(list: list),
      builder: (_, face) => header(face, [
        (
          icon: Icons.image_rounded,
          label: 'Cambiar portada',
          onTap: (context) => _pickFace(context, list),
        ),
        if (face.fixed)
          (
            icon: Icons.hide_image_rounded,
            label: 'Volver a la portada automática',
            onTap: (context) async {
              final model = Scope.of(context).library;
              await model.library.setListCover(list: list);
              model.changed();
            },
          ),
      ]),
    ),
  );
}

/// La app guarda su copia: la imagen elegida se puede borrar.
Future<void> _pickFace(BuildContext context, String list) async {
  final Scope(library: model, :data) = Scope.of(context);
  try {
    final bytes = await data.files.pickImage();
    if (bytes == null) return;
    final cover = await model.library.storeCover(bytes: bytes);
    if (cover == null) {
      if (context.mounted) notice(context, 'No se pudo leer esa imagen');
      return;
    }
    await model.library.setListCover(
      list: list,
      cover: cover.$1,
      color: cover.$2,
    );
    model.changed();
  } on PlatformException catch (e) {
    if (context.mounted) {
      notice(context, e.message ?? 'No se pudo abrir la imagen');
    }
  }
}

/// Cabecera teñida con el color de la carátula.
class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.detail,
    required this.cover,
    required this.color,
    required this.mark,
    required this.options,
    required this.list,
    required this.hero,
    required this.tracks,
  });

  final String title;
  final String detail;
  final String? cover;
  final int? color;
  final IconData? mark;
  final List<HeaderOption> options;
  final Object hero;

  /// Para acordarse de por dónde se va en ella.
  final String? list;
  final Future<List<Track>> Function(BuildContext) tracks;

  Future<void> _play(BuildContext context, {required bool shuffle}) async {
    final player = Scope.of(context).player;
    final all = await tracks(context);
    if (player.queue.shuffled != shuffle) await player.toggleShuffle();
    await player.play(all, null, list);
  }

  @override
  Widget build(BuildContext context) {
    final background = Tones.deep(color);
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final art = Hero(
      tag: hero,
      child: Cover(
        cover,
        size: wide ? 200 : 160,
        radius: coverCorner(32, wide ? 200 : 160),
        mark: mark,
      ),
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Texts.title.copyWith(color: Tones.titlesOn(background)),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          detail,
          style: Texts.detail.copyWith(color: Tones.mutedOn(background)),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Tones.accent(color),
                foregroundColor: Tones.on(Tones.accent(color)),
              ),
              onPressed: () => _play(context, shuffle: false),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Reproducir'),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Reproducir en aleatorio',
              onPressed: () => _play(context, shuffle: true),
              icon: const Icon(Icons.shuffle_rounded),
            ),
            IconButton(
              tooltip: 'Más opciones',
              onPressed: () => showTracksMenu(
                context,
                title: title,
                tracks: () => tracks(context),
                extra: [
                  for (final o in options)
                    (
                      icon: o.icon,
                      label: o.label,
                      onTap: () => o.onTap(context),
                    ),
                ],
              ),
              icon: const Icon(Icons.more_vert_rounded),
            ),
          ],
        ),
      ],
    );
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 16),
      sliver: SliverToBoxAdapter(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.vertical(
              bottom: Radius.circular(curved(40)),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              edge + 8,
              MediaQuery.paddingOf(context).top + 8,
              edge + 8,
              24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Transform.translate(
                  offset: const Offset(-12, 0),
                  child: const BackButton(),
                ),
                const SizedBox(height: 8),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      art,
                      const SizedBox(width: 24),
                      Expanded(child: words),
                    ],
                  )
                else ...[
                  art,
                  const SizedBox(height: 16),
                  words,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
