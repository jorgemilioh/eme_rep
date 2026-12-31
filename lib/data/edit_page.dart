import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../library/cover.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'edition.dart';
import 'song_data.dart';

/// Cambia a mano los datos de [tracks]. Devuelve `true` si algo cambió.
Future<bool> showEdit(
  BuildContext context,
  List<Track> tracks, {
  String? title,
}) async {
  if (tracks.isEmpty) return false;
  final said = await showOver<String>(context, EditPage(tracks, title: title));
  if (said == null) return false;
  if (context.mounted) notice(context, said);
  return true;
}

class EditPage extends StatefulWidget {
  const EditPage(this.tracks, {super.key, this.title});

  final List<Track> tracks;

  /// Cómo se llama lo elegido, si son varias.
  final String? title;

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  static const _numbers = {Field.year, Field.trackNo, Field.discNo};

  bool get _alone => widget.tracks.length == 1;
  Track get _first => widget.tracks.first;

  /// En varias a la vez no tiene sentido ponerles el mismo título o número.
  late final _fields = [
    for (final f in Field.values)
      if (f != Field.cover &&
          (_alone || (f != Field.title && f != Field.trackNo)))
        f,
  ];

  /// Lo que tienen ahora; `null` si no es igual en todas.
  late final Map<Field, String?> _before = {
    for (final f in _fields)
      f: switch ({for (final t in widget.tracks) f.of(t)}) {
        final all when all.length == 1 => all.single,
        _ => null,
      },
  };
  late final Map<Field, TextEditingController> _text = {
    for (final f in _fields)
      f: TextEditingController(text: _before[f])..addListener(_changed),
  };
  Uint8List? _cover;
  bool _saving = false;

  Map<Field, String> get _values => {
    for (final f in _fields)
      if (_text[f]!.text.trim() != (_before[f] ?? '')) f: _text[f]!.text.trim(),
  };

  bool get _untitled => _alone && _text[Field.title]!.text.trim().isEmpty;

  void _changed() => setState(() {});

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickCover() async {
    try {
      final bytes = await Scope.of(context).data.files.pickImage();
      if (bytes != null && mounted) setState(() => _cover = bytes);
    } on PlatformException catch (e) {
      if (mounted) notice(context, e.message ?? 'No se pudo abrir la imagen');
    }
  }

  Future<void> _save() async {
    final data = Scope.of(context).data;
    setState(() => _saving = true);
    final said = await data.edit(widget.tracks, _values, cover: _cover);
    if (mounted) Navigator.pop(context, said ?? 'Datos guardados');
  }

  /// Un toque de más no debe perder lo escrito.
  Future<void> _leave(bool left, Object? _) async {
    if (left || _saving) return;
    final sure = await confirm(
      context,
      title: '¿Salir sin guardar?',
      detail: 'Se pierde lo que has cambiado.',
      action: 'Salir',
    );
    if (sure && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final touched = _cover != null || _values.isNotEmpty;
    return PopScope<Object?>(
      canPop: !touched && !_saving,
      onPopInvokedWithResult: _leave,
      child: OverPage(
        title: 'Editar datos',
        // Arriba, para que el teclado no lo tape.
        actions: [
          FilledButton(
            onPressed: touched && !_untitled && !_saving ? _save : null,
            child: Text(_saving ? 'Guardando…' : 'Guardar'),
          ),
          const SizedBox(width: 12),
        ],
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Row(
              children: [
                if (_cover case final bytes?)
                  ClipRRect(
                    borderRadius: round(20),
                    child: Image.memory(
                      bytes,
                      width: 96,
                      height: 96,
                      cacheWidth: 288,
                      fit: BoxFit.cover,
                      semanticLabel: 'Carátula nueva',
                      errorBuilder: (_, _, _) =>
                          Cover(null, size: 96, radius: coverCorner(20, 96)),
                    ),
                  )
                else
                  Cover(_first.cover, size: 96, radius: coverCorner(20, 96)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _alone
                            ? _first.path.split(RegExp(r'[\\/]')).last
                            : joined([
                                widget.title ?? albumArtistOf(widget.tracks),
                                songs(widget.tracks.length),
                              ]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Texts.detail,
                      ),
                      const SizedBox(height: 8),
                      QuietButton(
                        'Cambiar carátula',
                        _saving ? null : _pickCover,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final f in _fields) _field(f),
        ],
      ),
    );
  }

  Widget _field(Field f) {
    final number = _numbers.contains(f);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Text(f.label, style: Texts.detail)),
          const SizedBox(height: 6),
          Semantics(
            label: f.label,
            child: TextField(
              controller: _text[f],
              enabled: !_saving,
              style: Texts.row,
              keyboardType: number ? TextInputType.number : TextInputType.text,
              textCapitalization: number
                  ? TextCapitalization.none
                  : TextCapitalization.sentences,
              textInputAction: f == _fields.last
                  ? TextInputAction.done
                  : TextInputAction.next,
              inputFormatters: [
                if (number) FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(number ? 4 : 500),
              ],
              decoration: InputDecoration(
                hintText: _before[f] == null
                    ? 'Distinto en cada canción'
                    : null,
                hintStyle: Texts.row.copyWith(color: Tones.muted),
                errorText: f == Field.title && _untitled
                    ? 'El título no puede quedar vacío'
                    : null,
                errorStyle: Texts.detail.copyWith(color: Tones.text),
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
        ],
      ),
    );
  }
}
