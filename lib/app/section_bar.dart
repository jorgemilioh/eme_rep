import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'shell.dart';

/// Barra flotante del móvil. El marcador va con el dedo de una sección a otra.
class SectionBar extends StatefulWidget {
  const SectionBar({
    super.key,
    required this.sections,
    required this.selected,
    required this.place,
    required this.onSelect,
  });

  static const height = 64.0;

  static bool get _full => AppTheme.current.sectionShape == BarShape.full;

  /// Lo que ocupa abajo, con su hueco.
  static double get room => height + gap;
  static double get gap => _full ? 0 : 12;

  final List<Section> sections;
  final Section selected;

  /// Por qué página van las secciones, también entre dos.
  final ValueListenable<double> place;
  final ValueChanged<Section> onSelect;

  @override
  State<SectionBar> createState() => _SectionBarState();
}

class _SectionBarState extends State<SectionBar>
    with SingleTickerProviderStateMixin {
  // Si solo la elegida lleva nombre, le hace falta más sitio que a las demás.
  static BarNames get _names => AppTheme.current.names;
  static double get _open => _names == BarNames.open ? 9 : 1;
  static double get _closed => _names == BarNames.open ? 4 : 1;

  // Con el nombre debajo del icono, una esquina más redonda se lo comería.
  static double get _corner => _names == BarNames.all ? 14 : 24;

  late final _at = AnimationController.unbounded(
    vsync: this,
    value: widget.sections.indexOf(widget.selected).toDouble(),
  );

  @override
  void initState() {
    super.initState();
    widget.place.addListener(_follow);
  }

  @override
  void didUpdateWidget(SectionBar old) {
    super.didUpdateWidget(old);
    if (old.place == widget.place) return;
    old.place.removeListener(_follow);
    widget.place.addListener(_follow);
  }

  void _follow() {
    final to = widget.place.value;
    // Al tocar una lejana, la página salta; el marcador hace el camino.
    if ((to - _at.value).abs() > .6 && !Motion.off(context)) {
      _at.animateTo(to, duration: Motion.calm, curve: Motion.curve);
    } else {
      _at.value = to;
    }
  }

  @override
  void dispose() {
    widget.place.removeListener(_follow);
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Tones.surface,
    shape: SectionBar._full ? Border(top: edgeLine) : cardShape(32),
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        8,
        8,
        8,
        // Pegada al borde, tapa también el hueco del sistema.
        SectionBar._full ? 8 + MediaQuery.paddingOf(context).bottom : 8,
      ),
      child: SizedBox(
        height: SectionBar.height - 16,
        child: LayoutBuilder(
          builder: (context, box) => AnimatedBuilder(
            animation: _at,
            builder: (context, _) => _bar(box.biggest),
          ),
        ),
      ),
    ),
  );

  Widget _bar(Size size) {
    final sections = widget.sections;
    final last = sections.length - 1.0;
    final unit = size.width / (_closed * last + _open);
    final at = _at.value.clamp(0.0, last);
    // Buscar no está en la barra: entonces no se marca ninguna.
    final marked = sections.contains(widget.selected);
    double near(int i) => marked ? (1 - (at - i).abs()).clamp(0.0, 1.0) : 0.0;
    Widget row(Color color, {required bool front}) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in sections.indexed)
          SizedBox(
            width: marked
                ? unit * (_closed + (_open - _closed) * near(i))
                : size.width / sections.length,
            child: front
                ? _face(s, near(i), color, unit * _open, seen: true)
                : Semantics(
                    selected: s == widget.selected,
                    button: true,
                    label: s.label,
                    excludeSemantics: true,
                    onTap: () => widget.onSelect(s),
                    child: InkWell(
                      borderRadius: round(_corner),
                      onTap: () => widget.onSelect(s),
                      child: _face(
                        s,
                        near(i),
                        color,
                        unit * _open,
                        seen: false,
                      ),
                    ),
                  ),
          ),
      ],
    );
    final marker = Rect.fromLTWH(
      unit * _closed * at,
      0,
      unit * _open,
      size.height,
    );
    return Stack(
      children: [
        row(Tones.muted, front: false),
        // La misma fila en los colores del marcador, y solo se ve lo que cae dentro.
        if (marked)
          IgnorePointer(
            child: ExcludeSemantics(
              child: ClipRRect(
                clipper: _Marker(marker, curved(_corner)),
                child: ColoredBox(
                  // Con un color de títulos, el nombre lo lleva; sin él, se invierte.
                  color: Tones.titled ? Tones.background : Tones.text,
                  child: row(
                    Tones.titled
                        ? Tones.titlesOn(Tones.background)
                        : Tones.background,
                    front: true,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// El icono y, según se acerca el marcador, su nombre. Sin [seen] solo ocupa su sitio.
  static Widget _face(
    Section s,
    double near,
    Color color,
    double room, {
    required bool seen,
  }) => _names == BarNames.all
      ? Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(s.icon, color: color, size: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  s.label,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ),
          ],
        )
      : Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(s.icon, color: color),
            if (near > 0 && _names == BarNames.open)
              ClipRect(
                child: Align(
                  alignment: Alignment.centerLeft,
                  widthFactor: near,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: room - 24),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6, right: 8),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          s.label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            // A medio camino se desvanece, y no se ve cortado.
                            color: color.withValues(
                              alpha: seen ? near * near : 0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
}

class _Marker extends CustomClipper<RRect> {
  const _Marker(this.rect, this.radius);

  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool shouldReclip(_Marker old) => old.rect != rect || old.radius != radius;
}
