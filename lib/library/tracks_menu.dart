import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/words.dart';
import '../data/edit_page.dart';
import '../data/review_page.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';

/// Una opción propia de la pantalla desde la que se abre el menú.
typedef MenuOption = ({IconData icon, String label, VoidCallback onTap});

/// Qué hacer con una canción, un álbum o una lista entera.
Future<void> showTracksMenu(
  BuildContext context, {
  required String title,
  required Future<List<Track>> Function() tracks,
  Track? single,
  List<MenuOption> extra = const [],
}) {
  final Scope(:library, :player) = Scope.of(context);
  Future<void> queued(
    Future<void> Function(List<Track>) put,
    String done,
  ) async {
    final list = await tracks();
    await put(list);
    if (context.mounted) notice(context, '$done: ${songs(list.length)}');
  }

  return _sheet(context, title, [
    (
      icon: Icons.playlist_play_rounded,
      label: 'Reproducir a continuación',
      onTap: () => queued(player.playNext, 'A continuación'),
    ),
    (
      icon: Icons.queue_music_rounded,
      label: 'Añadir a la cola',
      onTap: () => queued(player.addToQueue, 'En la cola'),
    ),
    (
      icon: Icons.playlist_add_rounded,
      label: 'Añadir a una lista',
      onTap: () async {
        final list = await tracks();
        if (context.mounted) await _choosePlaylist(context, list);
      },
    ),
    if (single != null)
      library.isLiked(single)
          ? (
              icon: Icons.heart_broken_rounded,
              label: 'Quitar de favoritas',
              onTap: () => library.toggleLike(single),
            )
          : (
              icon: Icons.favorite_rounded,
              label: 'Añadir a favoritas',
              onTap: () => library.toggleLike(single),
            ),
    if (single != null)
      (
        icon: Icons.manage_search_rounded,
        label: 'Completar datos',
        onTap: () async {
          // El de la cola o la lista puede ser de antes de otra corrección.
          final now = await tracks();
          if (context.mounted) await showReview(context, now);
        },
      ),
    if (single != null)
      (
        icon: Icons.edit_rounded,
        label: 'Editar datos',
        onTap: () async {
          final now = await tracks();
          if (context.mounted) await showEdit(context, now);
        },
      ),
    ...extra,
    if (single != null)
      (
        icon: Icons.delete_rounded,
        label: 'Eliminar del dispositivo',
        onTap: () => _discard(context, single),
      ),
  ]);
}

Future<void> _discard(BuildContext context, Track track) async {
  final Scope(:data, library: model) = Scope.of(context);
  final bool? forever;
  if (data.files.canErase) {
    forever = await _askForever(context, track);
  } else {
    final sure = await confirm(
      context,
      title: '¿Eliminar «${track.title}»?',
      detail:
          'Su archivo irá a la papelera de reciclaje. Si lo recuperas de '
          'ahí, vuelve a sus listas.',
      action: 'Eliminar',
    );
    forever = sure ? false : null;
  }
  if (forever == null || !context.mounted) return;
  // La fila desde la que se abrió el menú se va con la canción.
  final screen = Navigator.of(context).context;
  final said = await data.remove(track, forever: forever);
  if (said == null || !screen.mounted) return;
  if (!said.gone) {
    return notice(
      screen,
      'No se ha eliminado: el archivo está en uso o es de solo lectura.',
    );
  }
  final back = said.back;
  notice(
    screen,
    forever
        ? 'Eliminada para siempre'
        : back == null
        ? 'En la papelera de reciclaje'
        : 'En la papelera del móvil durante 30 días',
    action: back == null
        ? null
        : (
            'Deshacer',
            () async {
              if (await back()) await model.rescan();
            },
          ),
  );
}

/// Si se borra para siempre o va a la papelera. `null` si se cancela.
Future<bool?> _askForever(BuildContext context, Track track) =>
    showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Eliminar «${track.title}»?'),
        content: const Text(
          'En la papelera la puedes recuperar durante 30 días, pero sigue '
          'ocupando espacio. Para siempre lo libera ya y no se puede deshacer.',
        ),
        actionsOverflowButtonSpacing: 8,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar para siempre'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('A la papelera'),
          ),
        ],
      ),
    );

Future<void> _choosePlaylist(BuildContext context, List<Track> tracks) async {
  final model = Scope.of(context).library;
  final playlists = await model.library.playlists();
  if (!context.mounted) return;

  Future<void> add(int id, String name) async {
    final added = await model.library.addToPlaylist(
      id: id,
      tracks: Int64List.fromList([for (final t in tracks) t.id]),
    );
    model.changed();
    if (!context.mounted) return;
    notice(
      context,
      added == 0 ? 'Ya estaba en «$name»' : '${songs(added)} en «$name»',
    );
  }

  await _sheet(context, 'Añadir a', [
    (
      icon: Icons.add_rounded,
      label: 'Lista nueva',
      onTap: () async {
        final name = await askName(
          context,
          title: 'Lista nueva',
          action: 'Crear',
        );
        if (name == null) return;
        await add(await model.library.createPlaylist(name: name), name);
      },
    ),
    for (final p in playlists)
      (
        icon: Icons.queue_music_rounded,
        label: p.name,
        onTap: () => add(p.id, p.name),
      ),
  ]);
}

Future<void> _sheet(
  BuildContext context,
  String title,
  List<MenuOption> options,
) async {
  final chosen = await showModalBottomSheet<VoidCallback>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Tones.surface,
    constraints: BoxConstraints(
      maxWidth: 480,
      maxHeight: MediaQuery.sizeOf(context).height * .8,
    ),
    shape: sheetShape,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 24, 8, 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Texts.row.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final o in options)
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: round(20)),
              leading: Icon(o.icon),
              title: Text(
                o.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Texts.row,
              ),
              onTap: () => Navigator.pop(context, o.onTap),
            ),
        ],
      ),
    ),
  );
  // Con el menú ya cerrado, para que lo que abra quede encima.
  chosen?.call();
}
