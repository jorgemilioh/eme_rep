// Dibuja el logo en los formatos que piden Windows y el instalador. En Android es vectorial.
// flutter test tool/iconos.dart
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

const yellow = Color(0xFFFFC91F);
const black = Color(0xFF141002);

/// Las tres curvas, en un cuadro de 240. Su centro es (120, 119,5).
const mark =
    'M46 170V126a25 25 0 0 1 50 0V170V94a25 25 0 0 1 50 0V170V140a24 24 0 0 1 48 0V170';

/// «eme rep», con el mismo trazo. Empieza en x = 0 y se apoya en y = 170.
const word =
    'M0 137H64A32 32 0 1 0 47 166M103 170V128a22 22 0 0 1 44 0V170M147 128a22 22 0 0 1 44 0V170'
    'M234 137H298A32 32 0 1 0 281 166M379 170V134a28 28 0 0 1 28 -28M436 137H500A32 32 0 1 0 483 166'
    'M539 212V138a32 32 0 0 1 64 0a32 32 0 0 1 -64 0';
const wordWidth = 603.0;

/// Las órdenes de SVG que usan los dibujos de arriba.
Path drawn(String d) {
  final path = Path();
  final parts = RegExp(r'([MLHVAa])([^MLHVAa]*)').allMatches(d);
  var x = 0.0, y = 0.0;
  for (final part in parts) {
    final n = [
      for (final m in RegExp(r'-?[\d.]+').allMatches(part[2]!))
        double.parse(m[0]!),
    ];
    switch (part[1]!) {
      case 'M':
        path.moveTo(x = n[0], y = n[1]);
      case 'L':
        path.lineTo(x = n[0], y = n[1]);
      case 'H':
        path.lineTo(x = n[0], y);
      case 'V':
        path.lineTo(x, y = n[0]);
      case final arc:
        for (var i = 0; i + 6 < n.length; i += 7) {
          final from = arc == 'a' ? Offset(x, y) : Offset.zero;
          x = from.dx + n[i + 5];
          y = from.dy + n[i + 6];
          path.arcToPoint(
            Offset(x, y),
            radius: Radius.elliptical(n[i], n[i + 1]),
            largeArc: n[i + 3] == 1,
            clockwise: n[i + 4] == 1,
          );
        }
    }
  }
  return path;
}

Paint pen(double width) => Paint()
  ..color = black
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

void drawMark(Canvas canvas, Offset center, double scale, double width) {
  canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..scale(scale)
    ..translate(-120, -119.5)
    ..drawPath(drawn(mark), pen(width))
    ..restore();
}

Future<Image> picture(int w, int h, void Function(Canvas) paint) {
  final recorder = PictureRecorder();
  paint(Canvas(recorder));
  return recorder.endRecording().toImage(w, h);
}

Future<Uint8List> pixels(Image image, ImageByteFormat format) async =>
    (await image.toByteData(format: format))!.buffer.asUint8List();

/// Cuanto más pequeño, más grueso y más grande: así no se empasta.
Future<Image> icon(int side) => picture(side, side, (canvas) {
  final (scale, width) = switch (side) {
    <= 24 => (1.1, 26.0),
    <= 40 => (.98, 25.0),
    <= 64 => (.9, 23.0),
    _ => (.86, 22.0),
  };
  final s = side.toDouble();
  canvas.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(s * .2)),
    Paint()..color = yellow,
  );
  drawMark(canvas, Offset(s / 2, s / 2), s / 240 * scale, width);
});

/// De 256, en PNG; los demás en BMP, que entiende todo.
Future<Uint8List> ico(List<int> sides) async {
  final images = [
    for (final side in sides)
      if (side >= 256)
        await pixels(await icon(side), ImageByteFormat.png)
      else
        _dib(
          side,
          await pixels(await icon(side), ImageByteFormat.rawStraightRgba),
        ),
  ];
  final out = BytesBuilder();
  void u16(int v) => out.add([v & 255, v >> 8 & 255]);
  void u32(int v) => out.add([for (var i = 0; i < 4; i++) v >> 8 * i & 255]);
  u16(0);
  u16(1);
  u16(sides.length);
  var at = 6 + 16 * sides.length;
  for (final (i, side) in sides.indexed) {
    out.add([side & 255, side & 255, 0, 0]);
    u16(1);
    u16(32);
    u32(images[i].length);
    u32(at);
    at += images[i].length;
  }
  images.forEach(out.add);
  return out.toBytes();
}

Uint8List _dib(int side, Uint8List rgba) {
  final maskRow = (side + 31) ~/ 32 * 4;
  final data = ByteData(40 + side * side * 4 + maskRow * side)
    ..setUint32(0, 40, Endian.little)
    ..setInt32(4, side, Endian.little)
    ..setInt32(8, side * 2, Endian.little)
    ..setUint16(12, 1, Endian.little)
    ..setUint16(14, 32, Endian.little);
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final from = (y * side + x) * 4;
      final to = 40 + ((side - 1 - y) * side + x) * 4;
      for (final (i, c) in const [2, 1, 0, 3].indexed) {
        data.setUint8(to + i, rgba[from + c]);
      }
    }
  }
  return data.buffer.asUint8List();
}

void main() {
  testWidgets('iconos', (tester) async {
    await tester.runAsync(() async {
      await File('windows/runner/resources/app_icon.ico')
          .writeAsBytes(await ico(const [16, 20, 24, 32, 40, 48, 64, 256]));
      final to = await Directory('windows/instalador').create();
      // Una por cada tamaño de pantalla: 100, 150 y 200 %.
      for (final z in const [1.0, 1.5, 2.0]) {
        final name = '${(z * 100).round()}';
        final side = await picture((164 * z).round(), (314 * z).round(), (
          canvas,
        ) {
          canvas
            ..drawColor(yellow, BlendMode.src)
            ..scale(z);
          drawMark(canvas, const Offset(82, 128), .62, 22);
          canvas
            ..translate(82 - wordWidth * .23 / 2, 200)
            ..scale(.23)
            ..drawPath(drawn(word), pen(22));
        });
        await File('${to.path}/lateral-$name.png')
            .writeAsBytes(await pixels(side, ImageByteFormat.png));
        await File('${to.path}/esquina-$name.png').writeAsBytes(
          await pixels(await icon((58 * z).round()), ImageByteFormat.png),
        );
      }
    });
  });
}
