import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/tones.dart';
import 'web.dart';

/// Panel que busca en Internet y deja elegir uno de los resultados. `null` si se cierra.
Future<T?> showWebSearch<T extends Object>(
  BuildContext context, {
  required String title,
  required String detail,
  required String words,
  required Future<List<T>> Function(String words) search,
  required ({String title, List<String> details}) Function(T) row,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Tones.surface,
  constraints: const BoxConstraints(maxWidth: 560),
  shape: sheetShape,
  builder: (_) => _WebSearch<T>(
    title: title,
    detail: detail,
    words: words,
    search: search,
    row: row,
  ),
);

class _WebSearch<T extends Object> extends StatefulWidget {
  const _WebSearch({
    required this.title,
    required this.detail,
    required this.words,
    required this.search,
    required this.row,
  });

  final String title;
  final String detail;
  final String words;
  final Future<List<T>> Function(String) search;
  final ({String title, List<String> details}) Function(T) row;

  @override
  State<_WebSearch<T>> createState() => _WebSearchState<T>();
}

class _WebSearchState<T extends Object> extends State<_WebSearch<T>> {
  late final _words = TextEditingController(text: widget.words);
  List<T> _found = const [];
  String? _error;

  /// La última búsqueda pedida: una anterior que llega tarde no cuenta.
  int _asked = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    final mine = ++_asked;
    setState(() {
      _busy = true;
      _error = null;
    });
    var found = <T>[];
    String? error;
    try {
      found = await widget.search(words);
    } on WebException catch (e) {
      error = '${e.message}.';
    }
    if (!mounted || mine != _asked) return;
    setState(() {
      _busy = false;
      _found = found;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(
        top: 24,
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                widget.title,
                style: Texts.row.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Text(
                widget.detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Texts.row.copyWith(color: Tones.muted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextField(
                controller: _words,
                style: Texts.row,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  hintText: 'Título y artista',
                  hintStyle: Texts.row.copyWith(color: Tones.muted),
                  filled: true,
                  fillColor: Tones.background,
                  contentPadding: const EdgeInsets.all(16),
                  border: OutlineInputBorder(
                    borderRadius: round(20),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: IconButton(
                    tooltip: 'Buscar',
                    onPressed: () {
                      // Como la tecla de buscar: el teclado taparía los resultados.
                      FocusManager.instance.primaryFocus?.unfocus();
                      _search();
                    },
                    icon: const Icon(Icons.search_rounded),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(child: _results()),
          ],
        ),
      ),
    ),
  );

  Widget _results() {
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(
          heightFactor: 1,
          child: CircularProgressIndicator(semanticsLabel: 'Buscando'),
        ),
      );
    }
    if (_error != null || _found.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _error ?? 'No hay resultados. Prueba con menos palabras.',
          style: Texts.row.copyWith(color: Tones.muted),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: _found.length,
      itemBuilder: (_, i) {
        final (:title, :details) = widget.row(_found[i]);
        return InkWell(
          onTap: () => Navigator.pop(context, _found[i]),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.row,
                ),
                for (final d in details)
                  if (d.isNotEmpty) Text(d, style: Texts.detail),
              ],
            ),
          ),
        );
      },
    );
  }
}
