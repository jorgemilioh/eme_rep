import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/browser.dart';
import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../theme/tones.dart';

/// La clave personal con la que AcoustID deja reconocer canciones por su sonido.
Future<void> showSoundKey(BuildContext context) =>
    showOver<void>(context, const SoundPage());

class SoundPage extends StatefulWidget {
  const SoundPage({super.key});

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  late final _sound = Scope.of(context).data.sound;
  late final _key = TextEditingController(text: _sound.user)
    ..addListener(_changed);

  void _changed() => setState(() {});

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final data = Scope.of(context).data;
    final on = _key.text.isNotEmpty;
    try {
      await data.setSoundKey(_key.text);
    } on FileSystemException {
      if (mounted) notice(context, 'No se pudo guardar la clave');
      return;
    }
    if (!mounted) return;
    notice(context, on ? 'Clave guardada' : 'Clave borrada');
    Navigator.pop(context);
  }

  Future<void> _open() async {
    final opened = await Outside.acoustIdKey.open();
    if (!opened && mounted) notice(context, 'No se pudo abrir el navegador');
  }

  @override
  Widget build(BuildContext context) => OverPage(
    title: 'AcoustID',
    actions: [
      FilledButton(
        onPressed: _key.text != _sound.user ? _save : null,
        child: const Text('Guardar'),
      ),
      const SizedBox(width: 12),
    ],
    children: [
      _text(
        'Cuando una canción que buscas no aparece por su nombre, AcoustID '
        'puede reconocerla por cómo suena.',
      ),
      const SizedBox(height: 8),
      _text(
        'La canción no sale de tu dispositivo. Se envían su huella, que es un '
        'resumen que no se puede oír, su duración, la clave de Eme Rep y la '
        'tuya. AcoustID puede asociar a tu cuenta lo que busques.',
      ),
      const GroupTitle('Tu clave personal'),
      _text('Crea una cuenta gratuita, o entra en la tuya, y cópiala de allí.'),
      _field(),
      const SizedBox(height: 32),
      _text(
        'Tu clave se guarda solo en este dispositivo. AcoustID es gratis '
        'para uso no comercial.',
      ),
    ],
  );

  static Widget _text(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Text(text, style: Texts.row.copyWith(color: Tones.muted)),
  );

  Widget _field() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: 'Tu clave personal',
          child: TextField(
            controller: _key,
            style: Texts.row,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9_-]')),
              LengthLimitingTextInputFormatter(64),
            ],
            decoration: InputDecoration(
              hintText: 'Pega aquí la clave',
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
        const SizedBox(height: 12),
        QuietButton('Conseguirla en acoustid.org', _open),
      ],
    ),
  );
}
