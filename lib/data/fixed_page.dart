import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'choose_page.dart';
import 'song_data.dart';

/// Las canciones corregidas, para elegir en cuáles vuelven los datos de antes. `null` si se cierra.
Future<Set<int>?> showFixed(BuildContext context) =>
    showOver<Set<int>>(context, const FixedPage());

/// Solo se leen al abrirla, y solo se dibujan las filas que se ven.
class FixedPage extends StatefulWidget {
  const FixedPage({super.key});

  @override
  State<FixedPage> createState() => _FixedPageState();
}

class _FixedPageState extends State<FixedPage> {
  final _filter = TextEditingController();
  final Set<int> _chosen = {};
  List<Track>? _all;
  List<String> _plain = const [];
  List<Track> _seen = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_all == null) unawaited(_load());
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final Scope(:library, :data) = Scope.of(context);
    final found = await library.library.tracksById(
      ids: Int64List.fromList([...data.fixed]),
    );
    if (!mounted) return;
    final plain = {
      for (final t in found) t.id: folded('${t.title} ${t.artist} ${t.album}'),
    };
    setState(() {
      _all = found..sort((a, b) => plain[a.id]!.compareTo(plain[b.id]!));
      _plain = [for (final t in found) plain[t.id]!];
      _sift();
    });
  }

  void _sift() {
    final words = folded(_filter.text.trim());
    final all = _all ?? const [];
    _seen = [
      for (final (i, t) in all.indexed)
        if (_plain[i].contains(words)) t,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ids = [for (final t in _seen) t.id];
    final every = ids.isNotEmpty && ids.every(_chosen.contains);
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
                    const OverBar('Ya corregido'),
                    Expanded(
                      child: CrispScrollView(
                        slivers: [
                          SliverToBoxAdapter(child: _controls(ids, every)),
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
                                ? 'Elige canciones'
                                : 'Datos de antes en ${songs(_chosen.length)}',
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

  Widget _controls(List<int> ids, bool every) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Text(
          'Marca las canciones en las que quieras recuperar los datos que '
          'tenían antes de corregirlas.',
          style: Texts.row.copyWith(color: Tones.muted),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: FilterField(_filter, () => setState(_sift)),
      ),
      if (ids.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Tones.text,
              minimumSize: const Size(0, 48),
            ),
            onPressed: () => setState(
              () => every ? _chosen.removeAll(ids) : _chosen.addAll(ids),
            ),
            child: Text(
              every
                  ? 'Quitar todo'
                  : ids.length == _all?.length
                  ? 'Marcar todo'
                  : 'Marcar lo que se ve',
            ),
          ),
        )
      else if (_all != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Text(
            'Nada con «${_filter.text.trim()}».',
            style: Texts.row.copyWith(color: Tones.muted),
          ),
        ),
    ],
  );

  Widget _tile(Track t) {
    final on = _chosen.contains(t.id);
    return PickRow(
      title: t.title,
      detail: joined([t.artist, t.album]),
      cover: t.cover,
      on: on,
      onTap: () =>
          setState(() => on ? _chosen.remove(t.id) : _chosen.add(t.id)),
    );
  }
}
