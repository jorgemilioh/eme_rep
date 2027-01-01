import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../library/cover.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'choose_page.dart';
import 'data_model.dart';
import 'fixed_page.dart';
import 'review_page.dart';
import 'song_data.dart';
import 'sound_page.dart';

Future<void> showLibraryData(BuildContext context) =>
    showOver<void>(context, const LibraryDataPage());

/// Buscar los datos de lo que se elija, y lo ya corregido.
class LibraryDataPage extends StatelessWidget {
  const LibraryDataPage({super.key});

  @override
  Widget build(BuildContext context) {
    final data = Scope.of(context).data;
    return ListenableBuilder(
      listenable: data,
      builder: (context, _) {
        final sure = data.sure;
        final doubt = [
          for (final p in data.pending)
            if (!sure.contains(p)) p,
        ];
        final busy = data.working != null;
        final apart = {...data.unsaved, ...data.cut}.length;
        return OverPage(
          title: 'Datos de la música',
          children: [
            _text(
              'Busca en Apple Music y en MusicBrainz el artista, el álbum, el '
              'año, el género, el número de pista y la carátula de lo que '
              'elijas. Nada cambia hasta que lo apliques; entonces se guarda '
              'en tus archivos.',
            ),
            const SizedBox(height: 8),
            _text('Se envían el título, el artista, el álbum y la duración.'),
            _search(context, data),
            if (sure.isNotEmpty) ...[
              const GroupTitle('Coincide todo'),
              _button(
                FilledButton(
                  onPressed: busy ? null : data.applySure,
                  child: Text(
                    sure.length == 1 ? 'Aplicar' : 'Aplicar los ${sure.length}',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              for (final p in sure) _found(context, data, p),
            ],
            if (doubt.isNotEmpty) ...[
              const GroupTitle('Por comprobar'),
              for (final p in doubt) _found(context, data, p),
            ],
            if (data.missing.isNotEmpty) ...[
              const GroupTitle('Sin encontrar'),
              for (final tracks in data.missing)
                _Row(
                  tracks: tracks,
                  detail: 'Busca con otras palabras o edítalo a mano',
                  onTap: busy ? null : () => showReview(context, tracks),
                ),
            ],
            if (apart > 0) ...[
              const GroupTitle('Solo en la app'),
              _text(
                data.cut.isNotEmpty
                    ? 'La app se cerró mientras guardaba. Termínalo para que '
                          'todo suene bien.'
                    : apart == 1
                    ? '1 canción tiene datos que no están en su archivo.'
                    : '${songs(apart)} tienen datos que no están en sus '
                          'archivos.',
              ),
              const SizedBox(height: 12),
              _button(
                QuietButton(
                  'Guardar en los archivos',
                  busy ? null : data.saveAll,
                ),
              ),
            ],
            if (data.sound.app.isNotEmpty) ...[
              const GroupTitle('Reconocer por el sonido'),
              _text(
                data.sound.ready
                    ? 'Activado, para las canciones que no aparezcan por su '
                          'nombre. Se envían su huella y su duración a AcoustID.'
                    : 'Opcional: para las canciones que no aparezcan por su '
                          'nombre. Necesita una cuenta gratuita en AcoustID.',
              ),
              const SizedBox(height: 12),
              _button(
                QuietButton(
                  data.sound.ready ? 'Cambiar la clave' : 'Poner la clave',
                  () => showSoundKey(context),
                ),
              ),
            ],
            if (data.fixed.isNotEmpty) ...[
              const GroupTitle('Ya corregido'),
              _text(
                data.fixed.length == 1
                    ? '1 canción. Puedes volver a sus datos de antes.'
                    : '${songs(data.fixed.length)}. Puedes elegir en cuáles '
                          'vuelven los datos de antes.',
              ),
              const SizedBox(height: 12),
              _button(
                QuietButton(
                  'Ver canciones',
                  busy ? null : () => _undo(context, data),
                ),
              ),
            ],
            const SizedBox(height: 32),
            _text(dataCredit, small: true),
          ],
        );
      },
    );
  }

  static Widget _button(Widget button) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Align(alignment: Alignment.centerLeft, child: button),
  );

  static Widget _text(String text, {bool small = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Text(
      text,
      style: small ? Texts.detail : Texts.row.copyWith(color: Tones.muted),
    ),
  );

  Widget _search(BuildContext context, DataModel data) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.searching) ...[
          _progress(
            'Buscando',
            data.done,
            data.total,
            '${number(data.done)} de ${number(data.total)}, entre álbumes y '
                'canciones sueltas',
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (data.searching) ...[
              QuietButton(
                data.stopping ? 'Parando…' : 'Parar',
                data.stopping ? null : data.stop,
              ),
              QuietButton('Añadir más', () => _choose(context, data)),
            ] else ...[
              FilledButton(
                onPressed: () => _choose(context, data),
                child: const Text('Elegir qué buscar'),
              ),
              if (data.left > 0)
                QuietButton('Seguir con lo que queda', data.resume),
            ],
          ],
        ),
        if (data.working case final w?) ...[
          const SizedBox(height: 20),
          _progress(
            'Guardando',
            w.done,
            w.total,
            w.total == 0
                ? 'Guardando…'
                : 'Guardando: ${number(w.done)} de ${number(w.total)}',
          ),
        ],
        if (data.says ?? _ended(data) case final said?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(said, style: Texts.row),
          ),
      ],
    ),
  );

  static Widget _progress(String what, int done, int total, String text) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: total == 0 ? null : done / total,
            color: Tones.text,
            backgroundColor: Tones.surface,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            semanticsLabel: what,
          ),
          const SizedBox(height: 8),
          Text(text, style: Texts.detail),
        ],
      );

  static String? _ended(DataModel data) {
    if (data.searching || data.total == 0) return null;
    if (data.left > 0) {
      return 'Parado: ${number(data.done)} de ${number(data.total)}.';
    }
    return data.pending.isEmpty && data.missing.isEmpty
        ? 'Búsqueda terminada: no hay nada que cambiar.'
        : 'Búsqueda terminada.';
  }

  Future<void> _choose(BuildContext context, DataModel data) async {
    final chosen = await showChoose(context);
    if (chosen != null) await data.searchIn(chosen);
  }

  Future<void> _undo(BuildContext context, DataModel data) async {
    final chosen = await showFixed(context);
    if (chosen == null || !context.mounted) return;
    final yes = await confirm(
      context,
      title: '¿Volver a los datos de antes?',
      detail:
          'Se quita lo corregido en ${songs(chosen.length)}, y '
          '${chosen.length == 1 ? 'su archivo queda como estaba' : 'sus '
                    'archivos quedan como estaban'} al principio.',
      action: 'Volver',
    );
    if (yes) await data.undo(chosen);
  }

  static Widget _found(BuildContext context, DataModel data, Pending p) {
    String named(List<Change> all) =>
        {for (final c in all) c.field.label.toLowerCase()}.join(', ');
    final busy = data.working != null;
    return _Row(
      tracks: p.tracks,
      detail: joined([
        if (p.proposal.heard) 'Por el sonido',
        p.fills.isEmpty
            ? 'Distinto: ${named(p.others)}'
            : 'Añade ${named(p.fills)}',
      ]),
      onTap: busy
          ? null
          : () => showReview(context, p.tracks, found: p.proposal),
      onDiscard: busy ? null : () => data.discard(p),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.tracks,
    required this.detail,
    required this.onTap,
    this.onDiscard,
  });

  final List<Track> tracks;
  final String detail;
  final VoidCallback? onTap;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final first = tracks.first;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 12, 8),
        child: Row(
          children: [
            Cover(first.cover, size: 52, radius: coverCorner(16, 52)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tracks.length == 1 ? first.title : first.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Texts.row,
                  ),
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Texts.detail,
                  ),
                ],
              ),
            ),
            if (onDiscard case final discard?)
              IconButton(
                tooltip: 'Descartar',
                onPressed: discard,
                icon: const Icon(Icons.close_rounded),
              ),
          ],
        ),
      ),
    );
  }
}
