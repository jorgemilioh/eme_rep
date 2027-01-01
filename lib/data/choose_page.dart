import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../library/cover.dart';
import '../library/sections.dart' show splitPath;
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'song_data.dart';

/// Elegir de qué canciones buscar los datos. `null` si se cierra.
Future<Set<int>?> showChoose(BuildContext context) =>
    showOver<Set<int>>(context, const ChoosePage());

class ChoosePage extends StatefulWidget {
  const ChoosePage({super.key});

  @override
  State<ChoosePage> createState() => _ChoosePageState();
}

/// Una fila, con su texto listo para filtrar.
typedef _Row = ({String title, String detail, String? cover, List<int> ids});

class _ChoosePageState extends State<ChoosePage> {
  static const _names = {
    By.song: 'Canciones',
    By.album: 'Álbumes',
    By.artist: 'Artistas',
    By.folder: 'Carpetas',
  };

  final _filter = TextEditingController();
  final Set<int> _chosen = {};
  By _by = By.album;
  bool _lacking = true;
  List<_Row> _all = const [];
  List<String> _plain = const [];
  List<_Row> _seen = const [];
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ready) unawaited(_load());
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final (by, lacking) = (_by, _lacking);
    final found = await Scope.of(context).library.library
        .choices(by: by, lacking: lacking);
    if (!mounted || (by, lacking) != (_by, _lacking)) return;
    setState(() {
      _ready = true;
      _all = [for (final c in found) _row(by, c)];
      _plain = [for (final r in _all) folded('${r.title} ${r.detail}')];
      _sift();
    });
  }

  static _Row _row(By by, Choice c) {
    final ids = [...c.ids.inner];
    final (title, more) = by == By.folder
        ? splitPath(c.name)
        : (c.name, c.detail);
    return (
      title: title,
      detail: joined([more, if (by != By.song) songs(ids.length)]),
      cover: c.cover,
      ids: ids,
    );
  }

  void _sift() {
    final words = folded(_filter.text.trim());
    _seen = words.isEmpty
        ? _all
        : [
            for (final (i, r) in _all.indexed)
              if (_plain[i].contains(words)) r,
          ];
  }

  void _show({By? by, bool? lacking}) {
    setState(() {
      _by = by ?? _by;
      _lacking = lacking ?? _lacking;
      _all = _seen = const [];
      _ready = false;
    });
    unawaited(_load());
  }

  /// `null` si solo algunas.
  bool? _on(_Row r) {
    final n = r.ids.where(_chosen.contains).length;
    return n == 0 ? false : (n == r.ids.length ? true : null);
  }

  void _toggle(Iterable<_Row> rows, {required bool on}) => setState(() {
    for (final r in rows) {
      on ? _chosen.addAll(r.ids) : _chosen.removeAll(r.ids);
    }
  });

  @override
  Widget build(BuildContext context) {
    final every = _seen.isNotEmpty && _seen.every((r) => _on(r) ?? false);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    const OverBar('Elegir qué buscar'),
                    // Con letra muy grande y pantalla pequeña, los mandos también se desplazan.
                    Expanded(
                      child: CrispScrollView(
                        slivers: [
                          SliverToBoxAdapter(child: _controls(every)),
                          if (_ready && _seen.isEmpty)
                            SliverToBoxAdapter(child: _empty()),
                          SliverList.builder(
                            itemCount: _seen.length,
                            itemBuilder: (_, i) => _tile(_seen[i]),
                          ),
                          const SliverPadding(
                            padding: EdgeInsets.only(bottom: 16),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _chosen.isEmpty
                              ? null
                              : () => Navigator.pop(context, _chosen),
                          child: Text(
                            _chosen.isEmpty
                                ? 'Elige algo'
                                : 'Buscar datos de ${songs(_chosen.length)}',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(bool every) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 8),
      Choices(
        values: [..._names.keys],
        chosen: _by,
        label: (by) => _names[by]!,
        onChosen: (by) => _show(by: by),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        child: FilterField(_filter, () => setState(_sift)),
      ),
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        title: const Text('Solo lo que está incompleto', style: Texts.row),
        value: _lacking,
        onChanged: (v) => _show(lacking: v),
      ),
      if (_seen.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: Tones.text),
            onPressed: () => _toggle(_seen, on: !every),
            child: Text(
              every
                  ? 'Quitar todo'
                  : _seen.length == _all.length
                  ? 'Marcar todo'
                  : 'Marcar lo que se ve',
            ),
          ),
        ),
    ],
  );

  Widget _empty() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    child: Text(
      _filter.text.trim().isNotEmpty
          ? 'Nada con «${_filter.text.trim()}».'
          : _lacking
          ? 'Aquí está todo completo.'
          : 'No hay nada.',
      style: Texts.row.copyWith(color: Tones.muted),
    ),
  );

  Widget _tile(_Row r) {
    final on = _on(r);
    return PickRow(
      title: r.title,
      detail: r.detail,
      cover: r.cover,
      on: on,
      onTap: () => _toggle([r], on: on != true),
    );
  }
}

/// Lo que se escribe para ver menos filas.
class FilterField extends StatelessWidget {
  const FilterField(this.text, this.onChanged, {super.key});

  final TextEditingController text;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    style: Texts.row,
    textInputAction: TextInputAction.search,
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(
      hintText: 'Filtrar',
      hintStyle: Texts.row.copyWith(color: Tones.muted),
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: Tones.surface,
      contentPadding: const EdgeInsets.all(16),
      border: OutlineInputBorder(
        borderRadius: round(20),
        borderSide: BorderSide.none,
      ),
    ),
  );
}

/// Una fila que se marca. [on] es `null` si solo lo está en parte.
class PickRow extends StatelessWidget {
  const PickRow({
    super.key,
    required this.title,
    required this.detail,
    required this.cover,
    required this.on,
    required this.onTap,
  });

  final String title;
  final String detail;
  final String? cover;
  final bool? on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 12, 6),
      child: Row(
        children: [
          Cover(cover, size: 52, radius: coverCorner(16, 52)),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.row,
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.detail,
                ),
              ],
            ),
          ),
          Checkbox(
            value: on,
            tristate: true,
            onChanged: (_) => onTap(),
            semanticLabel: title,
          ),
        ],
      ),
    ),
  );
}
