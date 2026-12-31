import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/words.dart';
import '../../theme/tones.dart';
import '../player_model.dart';
import 'player_skin.dart';

/// Una radio cuyo dial es la canción: la aguja señala el minuto.
class RadioSkin extends PlayerSkin {
  const RadioSkin();

  @override
  String get id => 'radio';
  @override
  String get name => 'Radio';
  @override
  bool get framed => true;

  static double _corner(double radius, double unit) =>
      curved(radius).clamp(radius * .2, radius * 1.5) * unit;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final split = SkinPlan.split(size, safe);
    final box = _Box(split.art);
    return SkinPlan(
      art: split.art,
      cover: box.at(20, 44, 104, 104),
      radius: _corner(12, box.unit),
      controls: split.controls,
      lyrics: split.lyrics,
      lyricsSize: split.lyricsSize,
      small: split.small,
      hold: box.at(2, 26, 276, 212),
    );
  }

  @override
  Widget behind(SkinPlan plan, double lyrics) => Opacity(
    opacity: 1 - lyrics,
    child: Builder(
      builder: (context) {
        final player = Scope.of(context).player;
        // Los minutos del dial cambian con la canción, no con la aguja.
        return ListenableBuilder(
          listenable: Listenable.merge([player, player.engine.duration]),
          builder: (_, _) => RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: _Front(
                _Box(plan.art),
                total: player.total.inMilliseconds,
                corner: _corner(24, plan.art.width / 280),
                body: Drawn.body,
                line: Drawn.line,
                grille: Color.lerp(Drawn.body, Tones.text, .34)!,
                style: TextStyle(
                  fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                  color: Tones.text,
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget front(SkinPlan plan, double lyrics) {
    final box = _Box(plan.art);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: box.at(_Box.from - 4, 166, _Box.width + 8, 36),
          child: Opacity(
            opacity: 1 - lyrics,
            child: IgnorePointer(child: _Needle(box.unit)),
          ),
        ),
        Positioned.fill(child: StandardControls(plan)),
      ],
    );
  }
}

/// Medidas de la radio, dibujada sobre 280 × 262 en el centro de su cuadrado.
class _Box {
  _Box(Rect art)
    : unit = art.width / 280,
      origin = art.topLeft + Offset(0, art.width / 280 * 9);

  /// El dial, de lado a lado.
  static const from = 24.0, width = 232.0;

  final double unit;
  final Offset origin;

  Rect at(double left, double top, double width, double height) =>
      Rect.fromLTWH(
        left * unit,
        top * unit,
        width * unit,
        height * unit,
      ).shift(origin);
}

class _Front extends CustomPainter {
  const _Front(
    this.box, {
    required this.total,
    required this.corner,
    required this.body,
    required this.line,
    required this.grille,
    required this.style,
  });

  final _Box box;
  final int total;
  final double corner;
  final Color body;
  final Color line;
  final Color grille;
  final TextStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = box.unit;
    final shell = RRect.fromRectAndRadius(
      box.at(2, 26, 276, 212),
      Radius.circular(corner),
    );
    canvas
      ..drawRRect(shell, Paint()..color = body)
      ..drawRRect(
        shell,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 * unit
          ..color = line,
      );
    final slat = Paint()..color = grille;
    for (var i = 0; i < 9; i++) {
      canvas.drawRect(box.at(142, 48 + i * 12, 118, 4), slat);
    }
    final mark = Paint()..color = style.color!;
    for (var i = 0; i <= 24; i++) {
      canvas.drawRect(
        box.at(
          _Box.from + _Box.width * i / 24 - .75,
          i % 8 == 0 ? 174 : 179,
          1.5,
          i % 8 == 0 ? 20 : 10,
        ),
        mark,
      );
    }
    if (total == 0) return;
    for (var i = 0; i <= 3; i++) {
      final text = TextPainter(
        text: TextSpan(
          text: length(total * i ~/ 3),
          style: style.copyWith(fontSize: max(14, 13 * unit)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final at = box.at(_Box.from + _Box.width * i / 3, 207, 0, 0).topLeft;
      // Los de las puntas no se salen de la radio.
      text.paint(canvas, at - Offset(text.width * i / 3, 0));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_Front old) =>
      old.box.unit != box.unit ||
      old.box.origin != box.origin ||
      old.total != total ||
      old.corner != corner ||
      old.body != body ||
      old.line != line ||
      old.grille != grille ||
      old.style != style;
}

class _Needle extends StatelessWidget {
  const _Needle(this.unit);

  final double unit;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: player,
        builder: (_, _) => CustomPaint(
          size: Size.infinite,
          painter: _NeedlePainter(
            player,
            unit,
            Tones.accent(player.current?.color),
          ),
        ),
      ),
    );
  }
}

class _NeedlePainter extends CustomPainter {
  _NeedlePainter(this.player, this.unit, this.color)
    : super(repaint: player.position);

  final PlayerModel player;
  final double unit;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final total = player.total.inMilliseconds;
    final done = total == 0
        ? 0.0
        : (player.position.value.inMilliseconds / total).clamp(0.0, 1.0);
    final width = 5 * unit;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          4 * unit + _Box.width * unit * done - width / 2,
          0,
          width,
          size.height,
        ),
        Radius.circular(unit),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_NeedlePainter old) =>
      old.unit != unit || old.color != color || old.player != player;
}
