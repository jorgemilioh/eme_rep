import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/tones.dart';
import 'browser.dart';
import 'notice.dart';
import 'settings_page.dart';
import 'version.dart';

Future<void> showAbout(BuildContext context) =>
    showOver<void>(context, const AboutPage());

/// Qué es la app, quién la hace y de quién es cada parte.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  static Widget _text(String text, {double top = 0, bool quiet = true}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(24, top, 24, 0),
        child: Text(
          text,
          style: quiet ? Texts.row.copyWith(color: Tones.muted) : Texts.row,
        ),
      );

  static Widget _buttons(List<Widget> buttons) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
  );

  Future<void> _open(BuildContext context) async {
    final opened = await Outside.home.open();
    if (!opened && context.mounted) {
      notice(context, 'No se pudo abrir el navegador');
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = Outside.home.uri();
    return OverPage(
      title: 'Acerca de y licencias',
      children: [
        _text('$appName $appVersion', top: 8),
        const GroupTitle('Es un programa de código abierto'),
        _text(
          'Es gratis y totalmente libre: puedes usarlo para lo que quieras y '
          'como quieras.',
          quiet: false,
        ),
        _text(
          'También puedes ver cómo está hecho, copiarlo, modificarlo y '
          'compartirlo. Solo hay una condición: si repartes una versión '
          'modificada, tiene que seguir siendo libre, con la misma licencia '
          '(GPL-3.0).',
          top: 12,
        ),
        _text('Hecho con ayuda de inteligencia artificial.', top: 12),
        const GroupTitle('Código y contacto'),
        _text(
          'Para avisar de un fallo o proponer algo, escribe en el apartado '
          '«Issues» de ${home.host}${home.path}',
        ),
        _buttons([
          FilledButton(
            onPressed: () => _open(context),
            child: const Text('Abrir en GitHub'),
          ),
        ]),
        const GroupTitle('Lo que incluye'),
        _text(
          'El sonido es de libmpv (mpv y FFmpeg), con licencia LGPL-3.0 o '
          'posterior. También hay partes de otros proyectos libres, cada una '
          'con su licencia.',
        ),
        _buttons([
          QuietButton(
            'Ver las licencias',
            () => showOver<void>(context, const LicensesPage()),
          ),
        ]),
      ],
    );
  }
}

/// Las que Flutter no conoce. Solo se leen al abrir la lista.
bool _added = false;
void _addOurs() {
  if (_added) return;
  _added = true;
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'assets/licencias.txt',
      cache: false,
    );
    for (final one in text.split('\n${'-' * 80}\n')) {
      final cut = one.indexOf('\n\n');
      yield LicenseEntryWithLineBreaks(
        one.substring(0, cut).split('\n'),
        one.substring(cut + 2),
      );
    }
    yield LicenseEntryWithLineBreaks(const [
      'Letras de los temas',
    ], await rootBundle.loadString('assets/letras/OFL.txt', cache: false));
  });
}

/// De quién es cada parte; al tocar una, su licencia.
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  List<(String, List<LicenseEntry>)>? _all;

  @override
  void initState() {
    super.initState();
    _addOurs();
    unawaited(_load());
  }

  Future<void> _load() async {
    final by = <String, List<LicenseEntry>>{};
    await for (final one in LicenseRegistry.licenses) {
      for (final name in one.packages) {
        // El paquete de la propia app.
        (by[name == 'reproductor' ? appName : name] ??= []).add(one);
      }
    }
    if (!mounted) return;
    setState(
      () =>
          _all = [for (final e in by.entries) (e.key, e.value)]
            ..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    return _Lines(
      title: 'Licencias',
      count: all?.length ?? 1,
      line: (context, i) {
        if (all == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text('Leyendo…', style: Texts.detail),
          );
        }
        final (name, entries) = all[i];
        return InkWell(
          onTap: () => showOver<void>(context, _LicensePage(name, entries)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: Text(name, style: Texts.row),
          ),
        );
      },
    );
  }
}

class _LicensePage extends StatelessWidget {
  const _LicensePage(this.name, this.entries);

  final String name;
  final List<LicenseEntry> entries;

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final (i, e) in entries.indexed) ...[
        if (i > 0) null,
        ...e.paragraphs,
      ],
    ];
    return _Lines(
      title: name,
      count: lines.length,
      line: (_, i) => switch (lines[i]) {
        null => const SizedBox(height: 48),
        final p => Padding(
          padding: EdgeInsets.fromLTRB(
            24 + (p.indent > 0 ? p.indent.clamp(0, 4) * 12 : 0),
            0,
            24,
            12,
          ),
          child: Text(
            p.text,
            textAlign: p.indent == LicenseParagraph.centeredIndent
                ? TextAlign.center
                : null,
            style: Texts.detail,
          ),
        ),
      },
    );
  }
}

/// Una pantalla de muchas líneas: solo se dibujan las que se ven.
class _Lines extends StatelessWidget {
  const _Lines({required this.title, required this.count, required this.line});

  final String title;
  final int count;
  final Widget? Function(BuildContext, int) line;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.maybePop(context),
    },
    child: FocusScope(
      autofocus: true,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              OverBar(title),
              Expanded(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Scrollbar(
                      interactive: true,
                      child: ListView.builder(
                        primary: true,
                        padding: EdgeInsets.only(
                          bottom: MediaQuery.paddingOf(context).bottom + 24,
                        ),
                        itemCount: count,
                        itemBuilder: line,
                      ),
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
