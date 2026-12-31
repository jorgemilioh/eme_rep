import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../theme/tones.dart';
import '../player_model.dart';
import 'player_skin.dart';

/// Una cinta con la carátula de etiqueta: las ruedas giran y pasan la cinta de una a otra.
class CassetteSkin extends PlayerSkin {
  const CassetteSkin();

  @override
  String get id => 'casete';
  @override
  String get name => 'Casete';
  @override
  bool get framed => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final split = SkinPlan.split(size, safe);
    final shell = _Shell(split.art);
    return SkinPlan(
      art: split.art,
      cover: shell.at(22, 52, 236, 122),
      radius: shell.corner(10),
      controls: split.controls,
      lyrics: split.lyrics,
      lyricsSize: split.lyricsSize,
      small: split.small,
      hold: shell.at(2, 34, 276, 188),
    );
  }

  @override
  Widget behind(SkinPlan plan, double lyrics) => Opacity(
    opacity: 1 - lyrics,
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _Body(_Shell(plan.art), body: Drawn.body, line: Drawn.line),
      ),
    ),
  );

  @override
  Widget front(SkinPlan plan, double lyrics) {
    final shell = _Shell(plan.art);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: shell.window,
          child: Opacity(
            opacity: 1 - lyrics,
            child: IgnorePointer(child: _Window(shell, seen: lyrics < 1)),
          ),
        ),
        Positioned.fill(child: StandardControls(plan)),
      ],
    );
  }
}

/// Medidas de la cinta, dibujada sobre 280 × 262 en el centro de su cuadrado.
class _Shell {
  _Shell(Rect art)
    : unit = art.width / 280,
      origin = art.topLeft + Offset(0, art.width / 280 * 9);

  final double unit;
  final Offset origin;

  Rect at(double left, double top, double width, double height) =>
      Rect.fromLTWH(
        left * unit,
        top * unit,
        width * unit,
        height * unit,
      ).shift(origin);

  /// Nunca del todo recta ni redonda: tiene que seguir pareciendo una cinta.
  double corner(double radius) =>
      curved(radius).clamp(radius * .3, radius * 1.4) * unit;

  Rect get window => at(62, 96, 156, 68);
}

class _Body extends CustomPainter {
  const _Body(this.shell, {required this.body, required this.line});

  final _Shell shell;
  final Color body;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      shell.at(2, 34, 276, 188),
      Radius.circular(shell.corner(18)),
    );
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * shell.unit
      ..color = line;
    canvas
      ..drawRRect(box, Paint()..color = body)
      ..drawRRect(box, edge);
    Offset spot(double x, double y) => shell.origin + Offset(x, y) * shell.unit;
    canvas.drawPath(
      Path()..addPolygon([
        spot(66, 222),
        spot(76, 190),
        spot(204, 190),
        spot(214, 222),
      ], false),
      edge,
    );
    for (final x in const [104.0, 176.0]) {
      canvas.drawCircle(spot(x, 207), 4 * shell.unit, Paint()..color = line);
    }
  }

  @override
  bool shouldRepaint(_Body old) =>
      old.shell.unit != shell.unit ||
      old.shell.origin != shell.origin ||
      old.body != body ||
      old.line != line;
}

/// La ventana por la que se ven las ruedas: lo único que se repinta.
class _Window extends StatelessWidget {
  const _Window(this.shell, {required this.seen});

  final _Shell shell;
  final bool seen;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return Turning(
      // Tres vueltas de rueda, para que no todas tarden lo mismo.
      every: const Duration(seconds: 9),
      seen: seen,
      builder: (context, turn) => RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _Reels(
            player,
            turn,
            unit: shell.unit,
            corner: shell.corner(12),
            hole: Tones.background,
            line: Drawn.line,
            tape: Color.lerp(Tones.background, Tones.text, .42)!,
          ),
        ),
      ),
    );
  }
}

class _Reels extends CustomPainter {
  _Reels(
    this.player,
    this.turn, {
    required this.unit,
    required this.corner,
    required this.hole,
    required this.line,
    required this.tape,
  }) : super(repaint: Listenable.merge([turn, player.position]));

  final PlayerModel player;
  final Animation<double> turn;
  final double unit;
  final double corner;
  final Color hole;
  final Color line;
  final Color tape;

  static const _full = 32.0, _empty = 19.0, _hub = 17.0;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(corner),
    );
    canvas.drawRRect(box, Paint()..color = hole);
    final total = player.total.inMilliseconds;
    final done = total == 0
        ? 0.0
        : (player.position.value.inMilliseconds / total).clamp(0.0, 1.0);
    // La cinta es la misma: lo que suelta una rueda lo recoge la otra.
    double wound(double part) =>
        sqrt(_empty * _empty + (_full * _full - _empty * _empty) * part);
    final angle = turn.value * 2 * pi;
    _reel(canvas, const Offset(38, 34), wound(1 - done), angle * 3);
    _reel(canvas, const Offset(118, 34), wound(done), angle * 4);
    canvas.drawRRect(
      box,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * unit
        ..color = line,
    );
  }

  void _reel(Canvas canvas, Offset at, double radius, double angle) {
    canvas
      ..save()
      ..scale(unit)
      ..translate(at.dx, at.dy)
      ..drawCircle(Offset.zero, radius, Paint()..color = tape)
      ..drawCircle(Offset.zero, _hub, Paint()..color = hole)
      ..rotate(angle);
    final spoke = Paint()
      ..strokeWidth = 4
      ..color = line;
    for (var i = 0; i < 3; i++) {
      canvas
        ..drawLine(const Offset(-15, 0), const Offset(15, 0), spoke)
        ..rotate(pi / 3);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Reels old) =>
      old.unit != unit ||
      old.corner != corner ||
      old.hole != hole ||
      old.line != line ||
      old.tape != tape ||
      old.player != player;
}
