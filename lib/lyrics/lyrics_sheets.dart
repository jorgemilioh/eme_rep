import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../app/web.dart';
import '../theme/tones.dart';
import 'lyrics_edit_page.dart';
import 'lyrics_folder.dart';
import 'lyrics_model.dart';
import 'lyrics_search.dart';

/// Enseña u oculta la letra; si la canción no tiene, explica cómo ponérsela.
class LyricsButton extends StatelessWidget {
  const LyricsButton({super.key});

  @override
  Widget build(BuildContext context) {
    final Scope(:lyrics, :player) = Scope.of(context);
    return ListenableBuilder(
      listenable: lyrics,
      builder: (context, _) {
        final on = lyrics.showing;
        return IconButton(
          tooltip: on ? 'Ocultar letra' : 'Letra',
          isSelected: on,
          color: on
              ? Tones.accent(player.current?.color)
              : lyrics.lyrics == null
              ? Tones.mutedOn(Tones.stage(player.current?.color))
              : Tones.text,
          onPressed: lyrics.lyrics == null
              ? () => showNoLyrics(context)
              : lyrics.toggle,
          icon: Icon(on ? Icons.lyrics_rounded : Icons.lyrics_outlined),
        );
      },
    );
  }
}

Future<void> showNoLyrics(BuildContext context) =>
    _sheet(context, dim: true, builder: (_) => const _NoLyrics());

/// Sin oscurecer la letra, para ver el efecto mientras se ajusta.
Future<void> showLyricsDelay(BuildContext context) =>
    _sheet(context, dim: false, builder: (_) => const _Delay());

Future<void> _sheet(
  BuildContext context, {
  required bool dim,
  required WidgetBuilder builder,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Tones.surface,
  barrierColor: dim ? null : Colors.transparent,
  constraints: const BoxConstraints(maxWidth: 480),
  shape: sheetShape,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: builder(context),
    ),
  ),
);

final _title = Texts.row.copyWith(fontSize: 20, fontWeight: FontWeight.w600);

class _NoLyrics extends StatefulWidget {
  const _NoLyrics();

  @override
  State<_NoLyrics> createState() => _NoLyricsState();
}

class _NoLyricsState extends State<_NoLyrics> {
  String? _folder;
  bool _busy = false;
  String? _said;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_look());
  }

  Future<void> _look() async {
    final folder = await lyricsFolder();
    if (mounted) setState(() => _folder = folder);
  }

  Future<void> _choose() async {
    final model = Scope.of(context).lyrics;
    final String? name;
    try {
      name = await chooseLyricsFolder();
    } on PlatformException catch (e) {
      return setState(() => _said = '${e.message}.');
    }
    if (name == null) return;
    await model.reload();
    if (!mounted) return;
    if (model.lyrics == null) return setState(() => _folder = name);
    Navigator.pop(context);
    if (!model.wanted) await model.toggle();
  }

  void _write() {
    final track = Scope.of(context).lyrics.current;
    if (track == null) return;
    final navigator = Navigator.of(context)..pop();
    unawaited(showLyricsEdit(navigator.context, track));
  }

  static Widget _quiet(String label, VoidCallback onPressed) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: Tones.background,
      foregroundColor: Tones.text,
    ),
    onPressed: onPressed,
    child: Text(label),
  );

  Future<void> _search() async {
    final model = Scope.of(context).lyrics;
    final track = model.current;
    if (track == null) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    String? said;
    try {
      final found = await model.match(track);
      if (!mounted) return;
      if (found == null) {
        final navigator = Navigator.of(context)..pop();
        return unawaited(showLyricsSearch(navigator.context, track));
      }
      if (!found.instrumental) {
        Navigator.pop(context);
        if (!model.wanted) await model.toggle();
        return;
      }
      said = 'Es instrumental: no tiene letra.';
    } on WebException catch (e) {
      said = '${e.message}.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _said = said;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Esta canción no tiene letra', style: _title),
      const SizedBox(height: 8),
      Text(
        _said ??
            'Se puede buscar en LRCLIB, una base de letras gratuita. Se envían '
                'el título, el artista y la duración.',
        style: Texts.row.copyWith(color: Tones.muted),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _busy ? null : _search,
        child: Text(_busy ? 'Buscando…' : 'Buscar letra'),
      ),
      const SizedBox(height: 28),
      Text('Si ya la tienes', style: Texts.row),
      const SizedBox(height: 4),
      Text(
        'Escríbela, pégala o elige su archivo. También vale un .lrc con el '
        'mismo nombre que la canción, en su misma carpeta.',
        style: Texts.row.copyWith(color: Tones.muted),
      ),
      const SizedBox(height: 16),
      _quiet('Poner la letra', _write),
      if (lyricsNeedFolder) ...[
        const SizedBox(height: 16),
        Text(
          _folder == null
              ? 'Android pide que elijas la carpeta donde están las letras. '
                    'Solo hace falta una vez.'
              : 'Carpeta elegida: $_folder',
          style: Texts.row.copyWith(color: Tones.muted),
        ),
        const SizedBox(height: 20),
        _quiet(_folder == null ? 'Elegir carpeta' : 'Cambiar carpeta', _choose),
      ],
    ],
  );
}

class _Delay extends StatelessWidget {
  const _Delay();

  static const _step = Duration(milliseconds: 250);

  static String _label(LyricsModel m) {
    final s = m.delay.inMilliseconds / 1000;
    if (s == 0) return 'Sin ajustar';
    final text = s.abs().toStringAsFixed(2).replaceFirst('.', ',');
    return s > 0 ? '$text s después' : '$text s antes';
  }

  @override
  Widget build(BuildContext context) {
    final model = Scope.of(context).lyrics;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Tiempos de la letra', style: _title),
          const SizedBox(height: 4),
          Text(_label(model), style: Texts.row.copyWith(color: Tones.muted)),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: () => model.setDelay(model.delay - _step),
                child: const Text('Antes'),
              ),
              FilledButton(
                onPressed: () => model.setDelay(model.delay + _step),
                child: const Text('Después'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Tones.text,
                  minimumSize: const Size(0, 48),
                ),
                onPressed: model.delay == Duration.zero
                    ? null
                    : () => model.setDelay(Duration.zero),
                child: const Text('Restablecer'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
