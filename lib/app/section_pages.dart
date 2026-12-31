import 'package:material_ui/material_ui.dart';

import '../theme/motion.dart';
import 'shell.dart';

/// Las secciones, una al lado de otra: se pasa de una a otra con el dedo.
class SectionPages extends StatefulWidget {
  const SectionPages({
    super.key,
    required this.sections,
    required this.selected,
    required this.onSelect,
    required this.onMove,
  });

  final List<Section> sections;

  /// La que no está en [sections] deja la que hubiera.
  final Section selected;
  final ValueChanged<Section> onSelect;

  /// Avisa a cada paso, también entre dos páginas.
  final ValueChanged<double> onMove;

  @override
  State<SectionPages> createState() => _SectionPagesState();
}

class _SectionPagesState extends State<SectionPages> {
  late final PageController _pages = PageController(initialPage: _wanted ?? 0)
    ..addListener(() => widget.onMove(_pages.page!));

  int? get _wanted {
    final at = widget.sections.indexOf(widget.selected);
    return at < 0 ? null : at;
  }

  @override
  void didUpdateWidget(SectionPages old) {
    super.didUpdateWidget(old);
    final moved = old.sections.join() != widget.sections.join();
    if (!moved && old.selected == widget.selected) return;
    // Mover la página avisa a otros: mientras se pinta no se puede.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reach(jump: moved));
  }

  /// Con [jump], sin animar: al cambiar el orden, la abierta sigue siendo la misma.
  void _reach({required bool jump}) {
    final to = _wanted;
    if (!mounted || to == null || !_pages.hasClients) return;
    final from = _pages.page ?? 0;
    // La que se acaba de alcanzar con el dedo ya está llegando sola.
    if (!jump && from.round() == to) return;
    if (jump || (from - to).abs() > 1 || Motion.off(context)) {
      _pages.jumpToPage(to);
    } else {
      _pages.animateToPage(to, duration: Motion.calm, curve: Motion.curve);
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView(
    controller: _pages,
    onPageChanged: (i) => widget.onSelect(widget.sections[i]),
    children: [
      for (final s in widget.sections)
        _Page(key: ValueKey(s), seen: s == widget.selected, child: s.page),
    ],
  );
}

/// Se conserva al salir de la pantalla, con la lista por donde iba.
class _Page extends StatefulWidget {
  const _Page({super.key, required this.seen, required this.child});

  final bool seen;
  final Widget child;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with AutomaticKeepAliveClientMixin {
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PrimaryScrollController(
      controller: _scroll,
      // Solo vuela la carátula de la sección que se ve.
      child: HeroMode(enabled: widget.seen, child: widget.child),
    );
  }
}
