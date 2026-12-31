import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/tones.dart';

/// El nivel mientras se desliza el dedo: un altavoz con más ondas cuanto más alto, y el número.
class VolumeMark extends StatelessWidget {
  const VolumeMark(this.level, {super.key});

  final double level;

  static const size = Size(200, 200);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    // Un halo oscuro, sin caja, para verlo sobre cualquier carátula.
    decoration: const BoxDecoration(
      gradient: RadialGradient(colors: [Color(0xB3000000), Color(0x00000000)]),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CustomPaint(size: const Size(96, 72), painter: _Speaker(level)),
        const SizedBox(height: 4),
        Text(
          '${(level * 100).round()} %',
          textScaler: TextScaler.noScaling,
          style: Texts.title.copyWith(
            fontSize: 28,
            color: const Color(0xFFFFFFFF),
            // Las cifras no bailan al cambiar.
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _Speaker extends CustomPainter {
  const _Speaker(this.level);

  final double level;

  static const _waves = 3;
  static const _white = Color(0xFFFFFFFF);

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = _white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final middle = size.height / 2;
    final body = Path()
      ..moveTo(10, middle - 9)
      ..lineTo(20, middle - 9)
      ..lineTo(36, middle - 23)
      ..lineTo(36, middle + 23)
      ..lineTo(20, middle + 9)
      ..lineTo(10, middle + 9)
      ..close();
    canvas
      ..drawPath(body, Paint()..color = _white)
      // Suaviza las esquinas.
      ..drawPath(body, line);
    if (level <= 0) {
      for (final up in [-1.0, 1.0]) {
        canvas.drawLine(
          Offset(54, middle - 10 * up),
          Offset(74, middle + 10 * up),
          line,
        );
      }
      return;
    }
    // Cada onda se abre desde el centro mientras sube su tercio del volumen.
    for (var i = 0; i < _waves; i++) {
      final part = (level * _waves - i).clamp(0.0, 1.0);
      if (part == 0) break;
      final half = pi / 4 * part;
      canvas.drawArc(
        Rect.fromCircle(center: Offset(38, middle), radius: 16.0 + 13 * i),
        -half,
        half * 2,
        false,
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_Speaker old) => old.level != level;
}
