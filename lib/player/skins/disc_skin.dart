import 'package:material_ui/material_ui.dart';

import '../../theme/tones.dart';
import 'player_skin.dart';

/// Un CD con la carátula impresa, que gira despacio mientras suena.
class DiscSkin extends PlayerSkin {
  const DiscSkin();

  @override
  String get id => 'cd';
  @override
  String get name => 'CD';
  @override
  bool get framed => true;

  /// En proporción al cuadrado: el borde, la carátula, el centro y el agujero.
  static const _edge = .47, _print = .445, _hub = .13, _hole = .055;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final split = SkinPlan.split(size, safe);
    final radius = split.art.width * _print;
    return SkinPlan(
      art: split.art,
      cover: Rect.fromCircle(center: split.art.center, radius: radius),
      radius: radius,
      controls: split.controls,
      lyrics: split.lyrics,
      lyricsSize: split.lyricsSize,
      small: split.small,
      smallRadius: split.small.width / 2,
    );
  }

  @override
  Widget behind(SkinPlan plan, double lyrics) => Opacity(
    opacity: 1 - lyrics,
    child: CustomPaint(
      size: Size.infinite,
      painter: _Ring(
        plan.art,
        radius: _edge,
        hole: 0,
        body: Drawn.body,
        line: Drawn.line,
      ),
    ),
  );

  @override
  Widget cover(Widget child, double open) =>
      Spinning(open: open, every: const Duration(seconds: 6), child: child);

  @override
  Widget front(SkinPlan plan, double lyrics) => Stack(
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: Opacity(
            opacity: 1 - lyrics,
            // Aparte de lo que gira debajo: no se vuelve a pintar con cada vuelta.
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                painter: _Ring(
                  plan.art,
                  radius: _hub,
                  hole: _hole,
                  shine: _print,
                  body: Drawn.body,
                  line: Drawn.line,
                  inside: Tones.background,
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned.fill(child: StandardControls(plan)),
    ],
  );
}

class _Ring extends CustomPainter {
  const _Ring(
    this.art, {
    required this.radius,
    required this.hole,
    required this.body,
    required this.line,
    this.inside,
    this.shine = 0,
  });

  final Rect art;
  final double radius;
  final double hole;
  final Color body;
  final Color line;
  final Color? inside;

  /// Hasta dónde llega la luz, que no gira con el disco.
  final double shine;

  @override
  void paint(Canvas canvas, Size size) {
    final side = art.width;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = side / 140
      ..color = line;
    if (shine > 0) {
      const light = Color(0x3DFFFFFF);
      const none = Color(0x00FFFFFF);
      canvas.drawCircle(
        art.center,
        side * shine,
        Paint()
          ..shader =
              const SweepGradient(
                colors: [none, light, none, none, light, none, none],
                stops: [.05, .12, .19, .55, .62, .69, 1],
              ).createShader(
                Rect.fromCircle(center: art.center, radius: side * shine),
              ),
      );
    }
    canvas
      ..drawCircle(art.center, side * radius, Paint()..color = body)
      ..drawCircle(art.center, side * radius, edge);
    if (hole > 0) {
      canvas
        ..drawCircle(art.center, side * hole, Paint()..color = inside ?? body)
        ..drawCircle(art.center, side * hole, edge);
    }
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.art != art ||
      old.body != body ||
      old.line != line ||
      old.inside != inside;
}
