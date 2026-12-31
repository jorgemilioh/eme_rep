import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/web.dart';
import '../app/web_search.dart';
import '../app/words.dart';
import '../library/cover.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'data_model.dart';
import 'edit_page.dart';
import 'edition.dart';
import 'song_data.dart';

/// Busca los datos de una canción o de un álbum y deja elegir cuáles se cambian.
/// Devuelve `true` si algo cambió.
Future<bool> showReview(
  BuildContext context,
  List<Track> tracks, {
  Proposal? found,
}) async {
  if (tracks.isEmpty) return false;
  final data = Scope.of(context).data;
  // Deshacer vuelve al principio: con algo corregido de antes, se llevaría también eso.
  final first = !tracks.any((t) => data.fixed.contains(t.id));
  final said = await showOver<String>(context, ReviewPage(tracks, found));
  if (said == null) return false;
  // Se cambió a mano, y ya se ha avisado.
  if (said.isEmpty) return true;
  if (context.mounted) {
    notice(
      context,
      said,
      action: first && tracks.any((t) => data.fixed.contains(t.id))
          ? (
              'Deshacer',
              () async {
                final said = await data.undo(tracks.map((t) => t.id));
                if (said != null && context.mounted) notice(context, said);
              },
            )
          : null,
    );
  }
  return true;
}

class ReviewPage extends StatefulWidget {
  const ReviewPage(this.tracks, this.found, {super.key});

  final List<Track> tracks;
  final Proposal? found;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  late final DataModel _data = Scope.of(context).data;
  Proposal? _proposal;

  /// Se sabe antes que la imagen, que tarda bastante más.
  bool _hasCover = false;

  /// Si aún no se sabe si tiene.
  bool _seeking = false;
  Uint8List? _cover;
  String? _coverError;

  /// La última búsqueda: lo que llegue de una anterior no cuenta.
  int _asked = 0;
  List<Change> _changes = const [];
  final Set<(Field, bool)> _on = {};
  final Set<(Field, bool)> _open = {};
  String? _error;
  bool _busy = true;
  bool _applying = false;
  bool _started = false;

  bool get _alone => widget.tracks.length == 1;
  Track get _first => widget.tracks.first;
  String get _name => _alone ? _first.title : _first.album;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(
      _work(() async {
        if (widget.found case final found?) {
          _show(found, first: true);
          unawaited(_addCover(found.group, known: found.cover));
          return true;
        }
        return _use((await _data.search(widget.tracks)).firstOrNull);
      }),
    );
  }

  /// [find] enseña lo que encuentre. `false` si no hay nada.
  Future<void> _work(Future<bool> Function() find) async {
    final mine = ++_asked;
    setState(() {
      _busy = true;
      _error = null;
    });
    var found = true;
    String? error;
    try {
      found = await find();
    } on WebException catch (e) {
      error = '${e.message}.';
    }
    if (!mounted || mine != _asked) return;
    setState(() {
      _busy = false;
      // Si falla, sigue lo que ya se había encontrado.
      _error = error;
      if (!found) {
        _proposal = null;
        _changes = const [];
      }
    });
  }

  /// Enseña [edition] según se va sabiendo: cada consulta puede tardar varios segundos.
  Future<bool> _use(Edition? edition) async {
    if (edition == null || !mounted) return false;
    final mine = _asked;
    unawaited(_addCover(edition.group));
    final Edition full;
    if (_alone) {
      // De una canción ya se sabe todo, menos el género y el año del disco.
      setState(() => _busy = false);
      _show(propose(widget.tracks, edition), first: true);
      try {
        full = await _data.source.complete(edition);
      } on WebException {
        return true;
      }
    } else {
      full = await _data.source.complete(edition);
    }
    if (mounted && mine == _asked && !_applying) {
      _show(propose(widget.tracks, full), first: !_alone);
    }
    return true;
  }

  /// Marca lo que rellena huecos; lo que ya tiene el usuario no se cambia sin que lo pida.
  /// Si no es lo [first], respeta lo que haya marcado.
  void _show(Proposal found, {bool first = false}) {
    if (!mounted) return;
    (Field, bool) key(Change c) => (c.field, c.replaces);
    setState(() {
      final before = first ? const <(Field, bool)>{} : {..._changes.map(key)};
      if (first) {
        _on.clear();
        _open.clear();
      }
      _proposal = found;
      _changes = changesFor(
        _hasCover ? found.withCover() : found,
        widget.tracks,
      );
      final all = {..._changes.map(key)};
      _on
        ..retainAll(all)
        ..addAll(all.where((k) => !k.$2 && !before.contains(k)));
    });
  }

  Future<void> _addCover(String group, {bool known = false}) async {
    final mine = _asked;
    // Mientras tanto se pudo elegir otro disco.
    bool late() => !mounted || mine != _asked;
    void has(bool yes, {bool seeking = false}) {
      _hasCover = yes;
      _seeking = seeking;
      if (_proposal case final found?) _show(found);
    }

    _cover = _coverError = null;
    has(known, seeking: !known);
    try {
      final yes = known || await _data.source.hasCover(group);
      if (late()) return;
      if (!yes) return has(false);
      has(true);
      final cover = await _data.source.cover(group);
      if (late()) return;
      if (cover == null) return has(false);
      setState(() => _cover = cover);
    } on WebException catch (e) {
      if (late()) return;
      setState(() {
        _seeking = false;
        _coverError = '${e.message}.';
      });
    }
  }

  Future<void> _choose() async {
    final track = _first;
    final chosen = await showWebSearch<Edition>(
      context,
      title: 'Buscar sus datos',
      detail: _alone
          ? joined([_name, length(track.durationMs)])
          : joined([_name, songs(widget.tracks.length)]),
      words: _alone
          ? '${track.title} ${track.artist}'.trim()
          : '$_name ${albumArtistOf(widget.tracks)}'.trim(),
      search: (words) => _data.search(widget.tracks, words: words),
      row: (e) => (
        title: _alone ? e.songs.first.title : e.title,
        details: [
          if (_alone) joined([e.songs.first.artist, e.title]) else e.artist,
          joined([
            e.kind.label,
            e.year,
            if (_alone)
              e.songs.first.ms == null ? '' : length(e.songs.first.ms!)
            else
              songs(e.count),
          ]),
        ],
      ),
    );
    if (chosen != null && mounted) await _work(() => _use(chosen));
  }

  Future<void> _listen() => _work(() async {
    final found = await _data.listen(_first);
    if (found == null) {
      throw const WebException(
        'El sonido de este archivo no se puede analizar',
      );
    }
    if (found.isEmpty) {
      throw const WebException('AcoustID no conoce esta grabación');
    }
    return _use(found.first);
  });

  Future<void> _apply() async {
    setState(() => _applying = true);
    final chosen = [
      for (final c in _changes)
        if (_on.contains((c.field, c.replaces))) c,
      if (_seeking && _proposal != null)
        // Si acaba apareciendo, se pone sola.
        for (final c in changesFor(_proposal!.withCover(), widget.tracks))
          if (c.field == Field.cover && !c.replaces) c,
    ];
    final said = await _data.apply(_proposal!, chosen);
    if (mounted) Navigator.pop(context, said ?? 'Datos completados');
  }

  Future<void> _undo() async {
    setState(() => _applying = true);
    final said = await _data.undo(widget.tracks.map((t) => t.id));
    if (mounted) Navigator.pop(context, said ?? 'Como estaban antes');
  }

  Future<void> _edit() async {
    final changed = await showEdit(context, widget.tracks, title: _name);
    if (changed && mounted) Navigator.pop(context, '');
  }

  @override
  Widget build(BuildContext context) => OverPage(
    title: 'Completar datos',
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Row(
          children: [
            Cover(_first.cover, size: 72, radius: coverCorner(20, 72)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Texts.row.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _alone
                        ? joined([_first.artist, length(_first.durationMs)])
                        : joined([
                            albumArtistOf(widget.tracks),
                            songs(widget.tracks.length),
                          ]),
                    style: Texts.detail,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      if (_busy)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const CircularProgressIndicator(semanticsLabel: 'Buscando'),
              const SizedBox(height: 16),
              ValueListenableBuilder(
                valueListenable: _data.source.busy,
                builder: (_, busy, _) => Text(
                  busy
                      ? 'MusicBrainz está saturado. Sigo intentándolo…'
                      : 'Suele tardar unos segundos',
                  textAlign: TextAlign.center,
                  style: Texts.row.copyWith(color: Tones.muted),
                ),
              ),
            ],
          ),
        )
      else ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_status, style: Texts.row.copyWith(color: Tones.muted)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  QuietButton(
                    _proposal == null
                        ? 'Buscar con otras palabras'
                        : 'Elegir otro',
                    _applying ? null : _choose,
                  ),
                  if (_alone && _data.sound.ready)
                    QuietButton(
                      'Reconocer por el sonido',
                      _applying ? null : _listen,
                    ),
                  QuietButton('Editar a mano', _applying ? null : _edit),
                ],
              ),
            ],
          ),
        ),
        for (final replaces in [false, true])
          if (_changes.any((c) => c.replaces == replaces)) ...[
            GroupTitle(replaces ? 'Cambiar lo que tienes' : 'Rellenar'),
            for (final c in _changes)
              if (c.replaces == replaces) _row(c),
          ],
        if (_seeking && _proposal != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Row(
              children: [
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: 'Buscando la carátula',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.tracks.any((t) => t.cover == null) &&
                            _changes.isNotEmpty
                        ? 'Buscando su carátula. Puedes aplicar ya: si aparece, '
                              'se pondrá sola.'
                        : 'Buscando su carátula…',
                    style: Texts.detail,
                  ),
                ),
              ],
            ),
          ),
        if (_coverError case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sin la carátula: $error', style: Texts.detail),
                const SizedBox(height: 8),
                QuietButton(
                  'Volver a intentarlo',
                  _applying
                      ? null
                      : () => _addCover(_proposal!.group, known: _hasCover),
                ),
              ],
            ),
          ),
        if (_changes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _on.isEmpty || _applying ? null : _apply,
                child: Text(_applying ? 'Aplicando…' : 'Aplicar'),
              ),
            ),
          ),
      ],
      if (widget.tracks.any((t) => _data.fixed.contains(t.id)))
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: QuietButton(
              'Volver a los datos de antes',
              _applying ? null : _undo,
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
        child: Text(dataCredit, style: Texts.detail),
      ),
    ],
  );

  String get _status {
    if (_error case final e?) return e;
    final found = _proposal;
    if (found == null) return 'No se ha encontrado.';
    final one = found.values[_first.id]!;
    final name = joined([
      one[Field.album],
      one[Field.albumArtist],
      one[Field.year],
    ]);
    // Lo demás ya se aplicó.
    if (name.isEmpty) return 'Falta poner su carátula.';
    return _changes.isEmpty
        ? '$name. Ya lo tienes todo igual.'
        : 'Encontrado: $name';
  }

  Widget _row(Change c) {
    final key = (c.field, c.replaces);
    final on = _on.contains(key);
    void toggle() => setState(() => on ? _on.remove(key) : _on.add(key));
    return InkWell(
      onTap: toggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 24, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: on,
              onChanged: (_) => toggle(),
              semanticLabel: c.field.label,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.items.length == widget.tracks.length
                          ? c.field.label
                          : '${c.field.label} · ${songs(c.items.length)}',
                      style: Texts.detail,
                    ),
                    ..._values(c),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _values(Change c) {
    if (c.field == Field.cover) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: ClipRRect(
            borderRadius: round(20),
            child: switch (_cover) {
              final bytes? => Image.memory(
                bytes,
                width: 120,
                height: 120,
                cacheWidth: 360,
                fit: BoxFit.cover,
                semanticLabel: 'Carátula nueva',
                errorBuilder: (_, _, _) =>
                    const SizedBox.square(dimension: 120),
              ),
              _ => ColoredBox(
                color: Tones.surface,
                child: SizedBox.square(
                  dimension: 120,
                  child: _coverError == null
                      ? const Center(
                          child: CircularProgressIndicator(
                            semanticsLabel: 'Bajando la carátula',
                          ),
                        )
                      : const Icon(Icons.image_not_supported_rounded),
                ),
              ),
            },
          ),
        ),
        if (_cover == null && _coverError == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Tarda unos segundos. Puedes aplicar ya: se pondrá sola.',
              style: Texts.detail,
            ),
          ),
      ];
    }
    if (c.common case final to?) {
      return [
        Text(to, style: Texts.row),
        if (c.replaces)
          Text(
            'Ahora: ${c.before ?? 'distinto en cada canción'}',
            style: Texts.detail,
          ),
      ];
    }
    final key = (c.field, c.replaces);
    const few = 3;
    final all = _open.contains(key) || c.items.length <= few + 1;
    return [
      for (final (:track, :to) in all ? c.items : c.items.take(few))
        Text(
          c.field == Field.title
              ? '${track.title} → $to'
              : '${track.title}: $to',
          style: Texts.row,
        ),
      if (!all)
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Tones.text,
            minimumSize: const Size(0, 48),
            padding: EdgeInsets.zero,
          ),
          onPressed: () => setState(() => _open.add(key)),
          child: Text('Ver las ${c.items.length}'),
        ),
    ];
  }
}

/// Lo piden sus licencias.
const dataCredit =
    'Datos de Apple Music y MusicBrainz; los géneros de este, con licencia CC '
    'BY-NC-SA 3.0. Carátulas de TheAudioDB y Cover Art Archive.';
