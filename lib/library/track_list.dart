import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import '../theme/app_theme.dart';
import '../theme/tones.dart';
import 'cover.dart';
import 'library_model.dart';
import 'tracks_menu.dart';

/// Lista de canciones; al tocar una suena esa y siguen las demás en el mismo orden.
class TrackSliver extends StatelessWidget {
  const TrackSliver({
    super.key,
    required this.count,
    required this.at,
    required this.all,
    this.numbered = false,
    this.playlist,
    this.list,
  });

  TrackSliver.pages(
    TrackPages pages, {
    Key? key,
    bool numbered = false,
    int? playlist,
  }) : this(
         key: key,
         count: pages.count ?? 0,
         at: (i) => pages[i],
         all: pages.all,
         numbered: numbered,
         playlist: playlist,
         list: listOf(pages.filter),
       );

  final int count;
  final Track? Function(int) at;
  final Future<List<Track>> Function() all;

  /// Con el número de pista en lugar de la carátula.
  final bool numbered;

  /// Lista del usuario que se muestra: sus canciones se pueden mover y quitar.
  final int? playlist;

  /// De qué lista son, para acordarse de por dónde se va en ella.
  final String? list;

  static double get rowHeight => AppTheme.current.density.row;

  static double heightOf(BuildContext context) => grown(context, rowHeight);

  /// Con letra muy grande una fila crece, en lugar de cortar el texto. Lo mismo por arriba que por
  /// abajo, para que la carátula siga en píxeles enteros.
  static double grown(BuildContext context, double height) {
    final text = MediaQuery.textScalerOf(context).scale(1) * 39 + 4;
    return text <= height
        ? height
        : height + 2 * whole(context, (text - height) / 2);
  }

  @override
  Widget build(BuildContext context) {
    final Scope(library: model, :player) = Scope.of(context);
    final playlist = this.playlist;

    Widget row(BuildContext context, int i) {
      final track = at(i);
      if (track == null) return SizedBox(key: ValueKey(-i - 1));
      return ListenableBuilder(
        key: ValueKey(track.id),
        listenable: player,
        builder: (context, _) => TrackRow(
          track: track,
          current: player.current?.id == track.id,
          numbered: numbered,
          onTap: () async => player.play(await all(), i, list),
          onMenu: () => showTracksMenu(
            context,
            title: track.title,
            tracks: () async => [track],
            single: track,
            extra: [
              if (playlist != null)
                (
                  icon: Icons.playlist_remove_rounded,
                  label: 'Quitar de esta lista',
                  onTap: () async {
                    await model.library.removeFromPlaylist(
                      id: playlist,
                      track: track.id,
                    );
                    model.changed();
                  },
                ),
            ],
          ),
          handle: playlist == null ? null : i,
        ),
      );
    }

    if (playlist == null) {
      return SliverFixedExtentList.builder(
        itemExtent: heightOf(context),
        itemCount: count,
        itemBuilder: row,
      );
    }
    return SliverReorderableList(
      itemExtent: heightOf(context),
      itemCount: count,
      itemBuilder: row,
      onReorderItem: (from, to) async {
        final track = at(from);
        if (track == null || from == to) return;
        // `to` no cuenta la que se mueve.
        final next = to < from ? to : to + 1;
        await model.library.moveInPlaylist(
          id: playlist,
          track: track.id,
          before: next < count ? at(next)?.id : null,
        );
        model.changed();
      },
    );
  }
}

class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.current,
    required this.onTap,
    this.numbered = false,
    this.onMenu,
    this.onRemove,
    this.handle,
  });

  final Track track;
  final bool current;
  final bool numbered;
  final VoidCallback onTap;
  final VoidCallback? onMenu;
  final VoidCallback? onRemove;

  /// Su posición, si se puede arrastrar.
  final int? handle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => _row(withAlbum: !numbered && box.maxWidth >= 640),
  );

  Widget _row({required bool withAlbum}) {
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        selected: current,
        button: true,
        child: InkWell(
          onTap: onTap,
          onLongPress: onMenu,
          onSecondaryTap: onMenu,
          borderRadius: round(16),
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                if (numbered)
                  SizedBox(
                    width: 32,
                    child: Text(
                      '${track.trackNo ?? ''}',
                      textAlign: TextAlign.center,
                      style: Texts.detail,
                    ),
                  )
                else
                  Cover(
                    track.cover,
                    size: TrackSliver.rowHeight - 16,
                    radius: coverCorner(12, TrackSliver.rowHeight - 16),
                  ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 3,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: current
                            ? Texts.row.copyWith(
                                color: Tones.accent(track.color),
                                fontWeight: FontWeight.w600,
                              )
                            : Texts.row,
                      ),
                      if (track.artist.isNotEmpty)
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Texts.detail,
                        ),
                    ],
                  ),
                ),
                if (withAlbum)
                  Expanded(
                    flex: 2,
                    child: Text(
                      track.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Texts.detail,
                    ),
                  ),
                const SizedBox(width: 12),
                Text(length(track.durationMs), style: Texts.detail),
                if (onMenu != null)
                  IconButton(
                    tooltip: 'Más opciones',
                    onPressed: onMenu,
                    color: Tones.muted,
                    icon: const Icon(Icons.more_vert_rounded),
                  ),
                if (onRemove != null)
                  IconButton(
                    tooltip: 'Quitar',
                    onPressed: onRemove,
                    color: Tones.muted,
                    icon: const Icon(Icons.close_rounded),
                  ),
                if (handle case final i?)
                  ReorderableDragStartListener(
                    index: i,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 12, 8, 12),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: Tones.muted,
                          semanticLabel: 'Arrastrar para ordenar',
                        ),
                      ),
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
