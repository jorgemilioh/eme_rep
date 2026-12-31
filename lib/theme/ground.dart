import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import 'app_theme.dart';
import 'motion.dart';
import 'tones.dart';

/// El fondo de una pantalla: liso, un degradado, la carátula que suena o una imagen del usuario.
///
/// Arriba siempre es liso: así la cabecera, que se queda fija, no se nota al desplazar la lista.
/// La imagen ya está preparada en el disco, y se pinta aparte de lo que se mueve encima.
class Ground extends StatelessWidget {
  const Ground({super.key, required this.child, this.left = 0});

  /// Dónde empieza esta pantalla en la ventana, para que el fondo case con el de al lado.
  final double left;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.current;
    final plain =
        theme.fill == Fill.plain ||
        theme.fill == Fill.image && theme.image == null;
    return Material(
      color: Tones.background,
      // La misma forma con y sin fondo: al cambiar de tema, la lista sigue por donde iba.
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!plain)
            Positioned(
              left: -left,
              top: 0,
              width: MediaQuery.sizeOf(context).width,
              height: MediaQuery.sizeOf(context).height,
              child: const IgnorePointer(
                child: RepaintBoundary(child: _Fill()),
              ),
            ),
          Positioned.fill(key: const ValueKey('encima'), child: child),
        ],
      ),
    );
  }
}

class _Fill extends StatelessWidget {
  const _Fill();

  /// La altura en la que acaba lo liso, y en la que ya se ve todo.
  static const _solid = 120.0, _open = 320.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.current;
    final height = MediaQuery.sizeOf(context).height;
    final top = MediaQuery.viewPaddingOf(context).top;
    final from = ((top + _solid) / height).clamp(0.0, .6);
    final to = ((top + _open) / height).clamp(from + .1, 1.0);
    if (theme.fill == Fill.gradient) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Tones.background, Tones.background, Tones.second],
            stops: [0, from, 1],
          ),
        ),
      );
    }
    final background = Tones.background;
    final Scope(:player, :library) = Scope.of(context);
    Widget picture(String? file, {int? width}) => file == null
        ? const SizedBox.expand(key: ValueKey('nada'))
        : Image.file(
            File('${library.coversDir}/$file.jpg'),
            key: ValueKey(file),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: width,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            excludeFromSemantics: true,
            color: background.withValues(alpha: Tones.cloak),
            colorBlendMode: BlendMode.srcATop,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (theme.fill == Fill.image)
          picture('${theme.image}_f')
        else
          ListenableBuilder(
            listenable: player,
            builder: (context, _) => AnimatedSwitcher(
              duration: Motion.of(context, Motion.calm * 2),
              layoutBuilder: (current, previous) => Stack(
                fit: StackFit.expand,
                children: [...previous, ?current],
              ),
              child: picture(switch (player.current?.cover) {
                final cover? => '${cover}_b',
                null => null,
              }),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [background, background, background.withValues(alpha: 0)],
              stops: [0, from, to],
            ),
          ),
        ),
      ],
    );
  }
}
