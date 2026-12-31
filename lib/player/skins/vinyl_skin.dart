import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../theme/motion.dart';
import '../../theme/tones.dart';
import 'player_skin.dart';

/// Un disco que gira mientras suena. La aguja va por donde va la canción y se levanta en pausa.
class VinylSkin extends PlayerSkin {
  const VinylSkin();

  @override
  String get id => 'vinilo';
  @override
  String get name => 'Vinilo';
  @override
  bool get framed => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final split = SkinPlan.split(size, safe);
    final deck = _Deck(split.art);
    return SkinPlan(
      art: split.art,
      cover: Rect.fromCircle(center: deck.center, radius: deck.label),
      radius: deck.label,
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
    child: RepaintBoundary(
      child: CustomPaint(size: Size.infinite, painter: _Disc(_Deck(plan.art))),
    ),
  );

  @override
  Widget cover(Widget child, double open) => Spinning(
    open: open,
    // 33 vueltas por minuto.
    every: const Duration(milliseconds: 1800),
    child: child,
  );

  @override
  Widget front(SkinPlan plan, double lyrics) => Stack(
    children: [
      Positioned.fill(
        child: Opacity(opacity: 1 - lyrics, child: _Arm(_Deck(plan.art))),
      ),
      Positioned.fill(child: StandardControls(plan)),
    ],
  );
}

/// Medidas del tocadiscos, en proporción a su cuadrado.
class _Deck {
  _Deck(Rect art)
    : center = art.topLeft + Offset(art.width * .46, art.width * .54),
      pivot = art.topLeft + Offset(art.width * .93, art.width * .07),
      side = art.width;

  final Offset center;
  final Offset pivot;
  final double side;

  double get radius => side * .44;
  double get label => side * .165;
  double get arm => side * .62;

  /// Ángulo del brazo para que la aguja toque a esa distancia del centro.
  double angleAt(double distance) {
    final toCenter = center - pivot;
    final d = toCenter.distance;
    final cosine = (arm * arm + d * d - distance * distance) / (2 * arm * d);
    return toCenter.direction - acos(cosine.clamp(-1.0, 1.0));
  }

  /// Fuera del disco.
  double get resting => angleAt(side * .5);

  /// Del borde a la etiqueta según avanza la canción.
  double playing(double progress) =>
      angleAt(side * (.42 - .21 * progress.clamp(0.0, 1.0)));
}

class _Disc extends CustomPainter {
  const _Disc(this.deck);

  final _Deck deck;

  @override
  void paint(Canvas canvas, Size size) {
    final disc = Rect.fromCircle(center: deck.center, radius: deck.radius);
    canvas.drawCircle(
      deck.center,
      deck.radius,
      Paint()..color = const Color(0xFF0C0C0E),
    );
    // La luz sobre los surcos no gira con el disco.
    const light = Color(0x2EFFFFFF);
    const none = Color(0x00FFFFFF);
    canvas.drawCircle(
      deck.center,
      deck.radius,
      Paint()
        ..shader = const SweepGradient(
          colors: [none, light, none, none, light, none, none],
          stops: [.02, .1, .2, .52, .6, .7, 1],
        ).createShader(disc),
    );
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x66000000);
    for (var r = deck.label + 6; r < deck.radius - 4; r += 3) {
      canvas.drawCircle(deck.center, r, groove);
    }
    canvas.drawCircle(
      deck.center,
      deck.radius - .5,
      groove..color = const Color(0x33FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_Disc old) =>
      old.deck.center != deck.center || old.deck.side != deck.side;
}

class _Arm extends StatelessWidget {
  const _Arm(this.deck);

  final _Deck deck;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: Listenable.merge([player, player.position]),
        builder: (context, _) {
          final total = player.total.inMilliseconds;
          final progress = total == 0
              ? 0.0
              : player.position.value.inMilliseconds / total;
          return TweenAnimationBuilder(
            tween: Tween(
              end: player.playing ? deck.playing(progress) : deck.resting,
            ),
            duration: Motion.of(context, Motion.calm),
            curve: Motion.curve,
            builder: (_, angle, _) => CustomPaint(
              size: Size.infinite,
              painter: _ArmPainter(deck, angle, light: Tones.light),
            ),
          );
        },
      ),
    );
  }
}

class _ArmPainter extends CustomPainter {
  const _ArmPainter(this.deck, this.angle, {required this.light});

  final _Deck deck;
  final double angle;

  /// En un tema claro, el metal es más oscuro.
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final side = deck.side;
    final metal = light ? const Color(0xFF6E6E76) : const Color(0xFFD9D9DE);
    final way = Offset.fromDirection(angle);
    final needle = deck.pivot + way * deck.arm;
    // El eje del disco.
    canvas.drawCircle(
      deck.center,
      side * .012,
      Paint()..color = const Color(0xFF0C0C0E),
    );
    canvas.drawCircle(
      deck.pivot,
      side * .06,
      Paint()..color = const Color(0xFF2A2A2F),
    );
    canvas.drawLine(
      deck.pivot - way * side * .05,
      needle,
      Paint()
        ..color = metal
        ..strokeWidth = side * .014
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      needle - way * side * .07,
      needle,
      Paint()
        ..color = metal
        ..strokeWidth = side * .042
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(deck.pivot, side * .026, Paint()..color = metal);
  }

  @override
  bool shouldRepaint(_ArmPainter old) =>
      old.angle != angle || old.light != light || old.deck.side != deck.side;
}
