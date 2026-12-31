import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import 'library_model.dart';
import 'sections.dart';
import 'tracks_page.dart';

const _liked = Filter(kind: FilterKind.liked, value: '');
const _history = Filter(kind: FilterKind.history, value: '');
const _mostPlayed = Filter(kind: FilterKind.mostPlayed, value: '');

/// Favoritas, lo escuchado y las listas del usuario.
class ListsSection extends StatelessWidget {
  const ListsSection({super.key});

  @override
  Widget build(BuildContext context) => Loaded(
    also: Scope.of(context).player.faces,
    load: (l) => (
      l.count(filter: _liked),
      l.count(filter: _history),
      l.playlists(),
      [
        for (final f in [_liked, _history, _mostPlayed])
          l.listFace(list: listOf(f)!),
      ].wait,
    ).wait,
    builder: (context, data) {
      final (liked, played, playlists, faces) = data;
      final model = Scope.of(context).library;
      GroupRow own(
        IconData icon,
        String title,
        int count,
        Filter filter,
        Face face, {
        List<HeaderOption> options = const [],
      }) => GroupRow(
        mark: icon,
        cover: face.cover,
        title: title,
        detail: songs(count),
        onTap: () => openTracks(
          context,
          title: title,
          filter: filter,
          sort: Sort.own,
          cover: face.cover,
          color: face.color,
          mark: icon,
          options: options,
        ),
      );
      final fixed = [
        own(Icons.favorite_rounded, 'Favoritas', liked, _liked, faces[0]),
        own(
          Icons.history_rounded,
          'Historial',
          played,
          _history,
          faces[1],
          options: [
            (
              icon: Icons.delete_outline_rounded,
              label: 'Borrar historial',
              onTap: (context) => _clearHistory(context, model),
            ),
          ],
        ),
        own(
          Icons.bar_chart_rounded,
          'Más escuchadas',
          played,
          _mostPlayed,
          faces[2],
        ),
      ];
      return LibraryPage(
        id: 'listas',
        slivers: [
          PageTitle(
            'Listas',
            detail: number(playlists.length),
            actions: [
              IconButton(
                tooltip: 'Lista nueva',
                onPressed: () async {
                  final name = await askName(
                    context,
                    title: 'Lista nueva',
                    action: 'Crear',
                  );
                  if (name == null) return;
                  await model.library.createPlaylist(name: name);
                  model.changed();
                },
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
          GroupSliver(count: fixed.length, builder: (_, i) => fixed[i]),
          const SliverPadding(padding: EdgeInsets.only(top: 24)),
          GroupSliver(
            count: playlists.length,
            builder: (context, i) {
              final p = playlists[i];
              return GroupRow(
                cover: p.cover,
                title: p.name,
                detail: songs(p.tracks),
                onTap: () => openTracks(
                  context,
                  title: p.name,
                  filter: Filter(kind: FilterKind.playlist, value: '${p.id}'),
                  sort: Sort.own,
                  cover: p.cover,
                  color: p.color,
                  playlist: p.id,
                  options: [
                    (
                      icon: Icons.edit_rounded,
                      label: 'Cambiar nombre',
                      onTap: (context) => _rename(context, model, p),
                    ),
                    (
                      icon: Icons.delete_outline_rounded,
                      label: 'Borrar lista',
                      onTap: (context) => _delete(context, model, p),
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

Future<void> _rename(
  BuildContext context,
  LibraryModel model,
  Playlist playlist,
) async {
  final name = await askName(
    context,
    title: 'Cambiar nombre',
    action: 'Guardar',
    initial: playlist.name,
  );
  if (name == null) return;
  await model.library.renamePlaylist(id: playlist.id, name: name);
  model.changed();
  // La pantalla abierta aún lleva el nombre anterior.
  if (context.mounted) Navigator.of(context).pop();
}

Future<void> _delete(
  BuildContext context,
  LibraryModel model,
  Playlist playlist,
) async {
  final sure = await confirm(
    context,
    title: '¿Borrar «${playlist.name}»?',
    detail: 'No se puede deshacer. Las canciones siguen en tu biblioteca.',
    action: 'Borrar',
  );
  if (!sure) return;
  await model.library.deletePlaylist(id: playlist.id);
  model.changed();
  if (context.mounted) Navigator.of(context).pop();
}

Future<void> _clearHistory(BuildContext context, LibraryModel model) async {
  final sure = await confirm(
    context,
    title: '¿Borrar el historial?',
    detail: 'También se vacía «Más escuchadas». No se puede deshacer.',
    action: 'Borrar',
  );
  if (!sure) return;
  await model.library.clearHistory();
  model.changed();
}
