import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../theme/app_theme.dart';
import '../theme/tones.dart';

/// Carátula cuadrada, leída al tamaño en que se ve.
class Cover extends StatelessWidget {
  const Cover(
    this.name, {
    super.key,
    this.size,
    required this.radius,
    this.icon = Icons.music_note_rounded,
    this.decoded,
    this.mark,
    this.border,
  });

  final String? name;

  /// Sin tamaño, ocupa el ancho disponible.
  final double? size;
  final double radius;
  final IconData icon;

  /// Tamaño al que se lee la imagen, si va a cambiar de tamaño en pantalla.
  final double? decoded;

  /// Lo que oscurece la imagen para que se vea el símbolo sobre cualquiera.
  static const _shade = Color(0x9E000000);

  /// Los títulos claros también se ven ahí; los oscuros, no.
  static Color get _marked =>
      Tones.titled && Tones.titles.computeLuminance() > .4
      ? Tones.titles
      : const Color(0xFFFFFFFF);

  /// Un símbolo que siempre se ve; la imagen queda detrás, oscurecida.
  final IconData? mark;

  /// El ancho del borde, si no es el del tema.
  final double? border;

  @override
  Widget build(BuildContext context) {
    final corner = BorderRadius.circular(radius);
    final line = whole(context, border ?? AppTheme.current.border);
    final picture = ClipRRect(
      borderRadius: corner,
      // Acaba bajo el borde: si no, asoma por las esquinas y el borde se ve sucio.
      clipper: line <= 0 ? null : _Inside(line / 2, radius),
      child: size == null
          ? AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (context, box) => _image(context, box.maxWidth),
              ),
            )
          : SizedBox.square(dimension: size, child: _image(context, size!)),
    );
    if (line <= 0) return picture;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: corner,
        border: Border.all(color: Tones.line, width: line),
      ),
      child: picture,
    );
  }

  Widget _image(BuildContext context, double side) {
    final empty = ColoredBox(
      color: Tones.surface,
      child: Center(
        child: Icon(
          mark ?? icon,
          color: mark == null || !Tones.titled ? Tones.muted : Tones.titles,
          size: side * .4,
        ),
      ),
    );
    if (name == null) return empty;
    final pixels = ((decoded ?? side) * MediaQuery.devicePixelRatioOf(context))
        .ceil();
    // La pequeña mide 256.
    final file = pixels > 300 ? 'l' : 's';
    final image = Image.file(
      File('${Scope.of(context).library.coversDir}/${name}_$file.jpg'),
      cacheWidth: pixels,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, _, _) => empty,
      color: mark == null ? null : _shade,
      colorBlendMode: BlendMode.srcOver,
    );
    if (mark == null) return image;
    return Stack(
      fit: StackFit.expand,
      children: [
        image,
        Center(
          child: Icon(mark, color: _marked, size: side * .4),
        ),
      ],
    );
  }
}

class _Inside extends CustomClipper<RRect> {
  const _Inside(this.inset, this.radius);

  final double inset;
  final double radius;

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(
    (Offset.zero & size).deflate(inset),
    Radius.circular(max(0, radius - inset)),
  );

  @override
  bool shouldReclip(_Inside old) => old.inset != inset || old.radius != radius;
}
