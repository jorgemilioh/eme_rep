import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/browser.dart';
import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/song_names.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';

/// Escribir, pegar o corregir la letra de [track], y enseñarla al guardar.
Future<void> showLyricsEdit(BuildContext context, Track track) async {
  final model = Scope.of(context).lyrics;
  final text = await model.textOf(track);
  if (!context.mounted) return;
  final saved = await showOver<bool>(
    context,
    LyricsEditPage(track, text: text ?? ''),
  );
  if (saved != true) return;
  if (context.mounted) notice(context, 'Letra guardada');
  if (!model.wanted) await model.toggle();
}

class LyricsEditPage extends StatefulWidget {
  const LyricsEditPage(this.track, {super.key, required this.text});

  final Track track;

  /// La que tiene ahora; vacía si no tiene.
  final String text;

  @override
  State<LyricsEditPage> createState() => _LyricsEditPageState();
}

class _LyricsEditPageState extends State<LyricsEditPage> {
  late final _text = TextEditingController(text: widget.text)
    ..addListener(_changed);

  /// Es otra letra, y no la de antes corregida.
  late bool _other = widget.text.isEmpty;
  bool _saving = false;

  bool get _empty => _text.text.trim().isEmpty;
  bool get _touched => _text.text != widget.text;

  void _changed() => setState(() {});

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _replace(String text) {
    _other = true;
    _text.text = text;
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) return notice(context, 'No hay texto copiado');
    _replace(text);
  }

  Future<void> _open() async {
    final Scope(:data, :lyrics) = Scope.of(context);
    try {
      final bytes = await data.files.pickLyrics();
      if (bytes == null) return;
      final text = await lyrics.read(bytes);
      if (!mounted) return;
      if (text == null) return notice(context, 'Ese archivo no es una letra');
      _replace(text);
    } on PlatformException catch (e) {
      if (mounted) notice(context, e.message ?? 'No se pudo abrir el archivo');
    }
  }

  Future<void> _search() async {
    final (:title, :artist) = namesOf(widget.track).last;
    final opened = await Outside.search.open('letra $title $artist'.trim());
    if (!opened && mounted) notice(context, 'No se pudo abrir el navegador');
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final saved = await Scope.of(context).lyrics
        .write(widget.track, _text.text, other: _other);
    if (!mounted) return;
    if (saved) return Navigator.pop(context, true);
    setState(() => _saving = false);
    notice(context, 'Es demasiado larga para ser una letra');
  }

  Future<void> _leave(bool left, Object? _) async {
    if (left || _saving) return;
    final sure = await confirm(
      context,
      title: '¿Salir sin guardar?',
      detail: 'Se pierde lo que has escrito.',
      action: 'Salir',
    );
    if (sure && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_touched && !_saving,
    onPopInvokedWithResult: _leave,
    child: OverPage(
      title: widget.text.isEmpty ? 'Poner la letra' : 'Editar la letra',
      actions: [
        FilledButton(
          onPressed: _touched && !_empty && !_saving ? _save : null,
          child: Text(_saving ? 'Guardando…' : 'Guardar'),
        ),
        const SizedBox(width: 12),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Text(
            joined([widget.track.title, widget.track.artist]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Texts.row,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
          child: Text(
            'Si cada línea empieza por su tiempo, como [01:23.45], la letra '
            'sigue la canción. Se guarda en la app.',
            style: Texts.row.copyWith(color: Tones.muted),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // Con algo escrito, pega el propio campo: así no se pierde nada.
              if (_empty) QuietButton('Pegar', _paste),
              QuietButton('Elegir archivo', _open),
              QuietButton('Buscar en el navegador', _search),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Semantics(
            label: 'Letra',
            child: TextField(
              controller: _text,
              enabled: !_saving,
              minLines: 12,
              maxLines: null,
              style: Texts.row,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: 'Escribe o pega la letra',
                hintStyle: Texts.row.copyWith(color: Tones.muted),
                filled: true,
                fillColor: Tones.surface,
                contentPadding: const EdgeInsets.all(16),
                border: OutlineInputBorder(
                  borderRadius: round(20),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
