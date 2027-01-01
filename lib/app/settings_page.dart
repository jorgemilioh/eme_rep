import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/library_data_page.dart';
import '../library/hidden_folders.dart';
import '../lyrics/lyrics_folder.dart';
import '../theme/motion.dart';
import '../theme/theme_editor.dart';
import '../theme/tones.dart';
import 'about_page.dart';
import 'notice.dart';
import 'scope.dart';
import 'sections_order.dart';
import 'trial.dart';
import 'words.dart';

/// Pantallas que tapan la app entera, con un fundido.
Future<T?> showOver<T>(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<T>(
        transitionDuration: Motion.of(context, Motion.calm),
        reverseTransitionDuration: Motion.of(context, Motion.quick),
        pageBuilder: (_, _, _) => page,
        transitionsBuilder: (_, seen, _, page) =>
            FadeTransition(opacity: seen, child: page),
      ),
    );

/// Cabecera de esas pantallas.
class OverBar extends StatelessWidget {
  const OverBar(this.title, {super.key, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Volver',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Texts.title.copyWith(fontSize: 24),
            ),
          ),
        ),
        ...actions,
      ],
    ),
  );
}

/// Una de esas pantallas, con sus mandos en una columna.
class OverPage extends StatelessWidget {
  const OverPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });

  final String title;
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.maybePop(context),
    },
    // Un ámbito propio: al salir de un campo de texto, Escape sigue llegando aquí.
    child: FocusScope(
      autofocus: true,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              OverBar(title, actions: actions),
              Expanded(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: ListView(
                      padding: EdgeInsets.only(
                        bottom: MediaQuery.paddingOf(context).bottom + 24,
                      ),
                      children: children,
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

/// Título de un grupo de mandos.
class GroupTitle extends StatelessWidget {
  const GroupTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Texts.row.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

Future<void> showSettings(BuildContext context) =>
    showOver(context, const SettingsPage());

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _scope = Scope.of(context);
  AppLifecycleListener? _back;
  String _themes = '';
  bool _hasFolder = true;
  String? _lyrics;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_back != null) return;
    // El permiso se puede cambiar fuera de la app.
    _back = AppLifecycleListener(onResume: _load);
    _load();
  }

  Future<void> _load() async {
    final (themes, hasFolder, lyrics) = await (
      _scope.themes.folder(),
      _scope.themes.files.hasFolder(),
      lyricsFolder(),
    ).wait;
    if (!mounted) return;
    setState(() {
      _themes = themes;
      _hasFolder = hasFolder;
      _lyrics = lyrics;
    });
  }

  Future<void> _move({required bool toDefault}) async {
    final themes = _scope.themes;
    String? path;
    try {
      if (!toDefault) {
        path = await themes.files.chooseFolder();
        if (path == null) return;
      }
    } on PlatformException catch (e) {
      if (mounted) notice(context, e.message ?? 'No se pudo elegir la carpeta');
      return;
    }
    final done = await themes.moveTo(path);
    await _load();
    if (!mounted) return;
    notice(
      context,
      done
          ? 'Tus temas se guardan ahora en esa carpeta'
          : 'No se puede escribir en esa carpeta',
    );
  }

  Future<void> _leave() async {
    await _scope.themes.leave();
    await _load();
  }

  Future<void> _chooseLyrics() async {
    try {
      if (await chooseLyricsFolder() == null) return;
    } on PlatformException catch (e) {
      if (mounted) notice(context, e.message ?? 'No se pudo elegir la carpeta');
      return;
    }
    await _scope.lyrics.reload();
    await _load();
  }

  Future<void> _leaveLyrics() async {
    await leaveLyricsFolder();
    await _scope.lyrics.reload();
    await _load();
  }

  @override
  void dispose() {
    _back?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themes = _scope.themes;
    return ListenableBuilder(
      listenable: Listenable.merge([
        themes,
        _scope.lyrics,
        _scope.data,
        _scope.library,
      ]),
      builder: (context, _) => OverPage(
        title: 'Ajustes',
        children: [
          _Row(
            icon: Icons.palette_rounded,
            title: 'Tema',
            detail: themes.theme.name.isEmpty
                ? 'Sin guardar'
                : themes.theme.name,
            onTap: () => showThemeEditor(context),
          ),
          _Row(
            icon: Icons.library_music_rounded,
            title: 'Datos de la música',
            detail: switch (_scope.data) {
              final d when d.searching => 'Buscando: ${d.done} de ${d.total}',
              final d when d.pending.isNotEmpty =>
                '${d.pending.length} por revisar',
              _ =>
                'Completar artista, álbum, año, '
                    'género y carátula',
            },
            onTap: () => showLibraryData(context),
          ),
          _Row(
            icon: Icons.visibility_off_rounded,
            title: 'Carpetas ocultas',
            detail: _scope.library.hidden.isEmpty
                ? 'Ninguna'
                : folders(_scope.library.hidden.length),
            onTap: () => showHidden(context),
          ),
          const GroupTitle('Carpeta de temas'),
          _Text(
            !_hasFolder
                ? 'Sin elegir: tus temas se guardan solo dentro de la app. '
                      'Con una carpeta, los que pongas en ella aparecen solos.'
                : themes.folderWorks
                ? _themes
                : 'No se puede usar $_themes. Tus temas '
                      'siguen guardados en la app.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: () => _move(toDefault: false),
                  child: Text(
                    _hasFolder ? 'Cambiar carpeta' : 'Elegir carpeta de temas',
                  ),
                ),
                if (!themes.files.shares)
                  QuietButton(
                    'Abrir carpeta',
                    () => themes.files.reveal(_themes),
                  ),
                if (themes.files.optional && _hasFolder)
                  QuietButton('Dejar de usarla', _leave)
                else if (!themes.files.optional && themes.ownFolder)
                  QuietButton(
                    'Usar la de siempre',
                    () => _move(toDefault: true),
                  ),
              ],
            ),
          ),
          const GroupTitle('Letras'),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: const Text(
              'Buscar en Internet las que falten',
              style: Texts.row,
            ),
            subtitle: Text(
              'Cuando suena una canción sin letra, envía su '
              'título, artista y duración a lrclib.net',
              style: Texts.detail,
            ),
            value: _scope.lyrics.auto,
            onChanged: _scope.lyrics.setAuto,
          ),
          if (lyricsNeedFolder) ...[
            const GroupTitle('Carpeta de letras'),
            _Text(
              _lyrics ??
                  'Sin elegir. Si tienes letras .lrc junto a tus canciones, '
                      'elige la carpeta de tu música.',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  QuietButton(
                    _lyrics == null
                        ? 'Elegir carpeta de letras'
                        : 'Cambiar carpeta de letras',
                    _chooseLyrics,
                  ),
                  if (_lyrics != null)
                    QuietButton('Dejar de usarla', _leaveLyrics),
                ],
              ),
            ),
          ],
          const GroupTitle('Secciones de la biblioteca'),
          const SectionsOrder(),
          const SizedBox(height: 24),
          _Row(
            icon: Icons.info_outline_rounded,
            title: 'Acerca de y licencias',
            detail: 'Código abierto y contacto',
            onTap: () => showAbout(context),
          ),
          if (trial) ...[
            const GroupTitle('Medidas de esta prueba'),
            _Text(Measures.now.text),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: QuietButton('Copiar', () async {
                  await Clipboard.setData(
                    ClipboardData(text: Measures.now.text),
                  );
                  if (context.mounted) notice(context, 'Medidas copiadas');
                }),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Text extends StatelessWidget {
  const _Text(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Text(text, style: Texts.row.copyWith(color: Tones.muted)),
  );
}

/// Un botón que no es lo principal.
class QuietButton extends StatelessWidget {
  const QuietButton(this.label, this.onPressed, {super.key});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: Tones.surface,
      foregroundColor: Tones.text,
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

/// Botones de los que solo vale uno.
class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.values,
    required this.chosen,
    required this.label,
    required this.onChosen,
    this.font,
  });

  /// La letra con la que se escribe cada una, si lo que se elige son letras.
  final String? Function(T)? font;
  final List<T> values;
  final T chosen;
  final String Function(T) label;
  final ValueChanged<T> onChosen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final v in values)
          ChoiceChip(
            label: Text(label(v)),
            selected: v == chosen,
            onSelected: (_) => onChosen(v),
            showCheckmark: false,
            labelStyle: Texts.row.copyWith(
              color: v == chosen ? Tones.background : Tones.text,
              fontFamily: font?.call(v),
            ),
            labelPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 4,
            ),
            selectedColor: Tones.text,
            backgroundColor: Tones.surface,
            side: BorderSide(color: Tones.muted.withValues(alpha: .4)),
            shape: RoundedRectangleBorder(borderRadius: round(20)),
          ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Row(
        children: [
          Icon(icon, color: Tones.text),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Texts.row),
                Text(detail, style: Texts.detail),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, color: Tones.muted),
        ],
      ),
    ),
  );
}
