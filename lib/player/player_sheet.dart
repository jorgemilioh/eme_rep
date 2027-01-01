import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../library/cover.dart';
import '../lyrics/lyrics_view.dart';
import '../src/rust/api/library.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'mini_player.dart';
import 'now_playing.dart';
import 'skins/player_skin.dart';
import 'song_swipe.dart';
import 'speed_controls.dart';
import 'volume_controls.dart';

/// De dónde sale el reproductor grande: la tarjeta flotante o el panel lateral.
class SheetOrigin {
  const SheetOrigin({
    required this.card,
    required this.cover,
    required this.radius,
    required this.mini,
  });

  final Rect card;
  final Rect cover;
  final double radius;

  /// Si recogido se ve como mini reproductor. Desde el panel, recogido no se ve.
  final bool mini;
}

/// El mini reproductor y el grande son la misma tarjeta, que crece y se recoge con el dedo.
class PlayerSheet extends StatefulWidget {
  const PlayerSheet({super.key, required this.origin});

  final SheetOrigin origin;

  @override
  State<PlayerSheet> createState() => PlayerSheetState();
}

class PlayerSheetState extends State<PlayerSheet>
    with SingleTickerProviderStateMixin {
  late final _open = AnimationController.unbounded(vsync: this);

  /// Cuánto recorre el dedo de cerrado a abierto.
  double _travel = 1;

  /// Mientras se vea algo del reproductor grande, el botón atrás lo recoge.
  bool get covering => _open.value > 0;

  void open() => _settle(1);
  void close() => _settle(0);

  void _settle(double to, [double velocity = 0]) {
    if (Motion.off(context)) {
      _open.value = to;
      return;
    }
    _open.animateWith(
      // Acaba justo en 0 o en 1: de eso depende el botón atrás.
      SpringSimulation(
        Motion.spring,
        _open.value,
        to,
        velocity,
        snapToEnd: true,
      ),
    );
  }

  void _drag(DragUpdateDetails d) =>
      _open.value = (_open.value - (d.primaryDelta ?? 0) / _travel).clamp(0, 1);

  void _release(DragEndDetails d) {
    final velocity = -(d.primaryVelocity ?? 0) / _travel;
    // Un gesto rápido manda más que la posición.
    final up = velocity.abs() > .8 ? velocity > 0 : _open.value > .5;
    _settle(up ? 1 : 0, velocity);
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Scope(:player, :settings, :lyrics) = Scope.of(context);
    final origin = widget.origin;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        _travel = (origin.card.top).clamp(200.0, double.infinity);
        return ListenableBuilder(
          listenable: Listenable.merge([player, settings, lyrics]),
          builder: (context, _) {
            final skin = PlayerSkin.of(settings);
            final safe = MediaQuery.paddingOf(context);
            final plan = skin.plan(size, safe);
            final track = player.current;
            if (track == null) return const SizedBox();
            final backdrop = Backdrop(track);
            return TweenAnimationBuilder(
              tween: Tween<double>(end: lyrics.showing ? 1 : 0),
              duration: Motion.of(context, Motion.calm),
              curve: Motion.curve,
              builder: (context, words, _) {
                final behind = skin.behind(plan, words);
                final front = MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.2,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      skin.front(plan, words),
                      if (words > 0)
                        Positioned.fromRect(
                          rect: plan.lyrics,
                          child: IgnorePointer(
                            ignoring: words < .5,
                            child: Opacity(
                              opacity: words,
                              child: LyricsView(fontSize: plan.lyricsSize),
                            ),
                          ),
                        ),
                      Positioned(
                        left: safe.left + 12,
                        right: safe.right + 12,
                        top: safe.top + 8,
                        child: PlayerBar(onClose: close),
                      ),
                      SpeedGesture(
                        zone: words > .5 ? plan.lyrics : plan.hold,
                        shown: words > .5
                            ? plan.lyrics.center
                            : plan.hold.center,
                      ),
                      VolumeGesture(
                        zone: _volumeZone(plan, size, safe, words),
                        shown: words > .5
                            ? plan.lyrics.center
                            : plan.art.center,
                      ),
                    ],
                  ),
                );
                return AnimatedBuilder(
                  animation: _open,
                  builder: (context, _) => PopScope(
                    canPop: !covering,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop && covering) close();
                    },
                    child: _open.value <= 0 && !origin.mini
                        ? const SizedBox()
                        : GestureDetector(
                            onVerticalDragUpdate: _drag,
                            onVerticalDragEnd: _release,
                            // Abierto, lo de detrás no se lee en voz alta.
                            child: BlockSemantics(
                              blocking: _open.value > .5,
                              child: _stack(
                                size,
                                skin,
                                plan,
                                words,
                                track,
                                behind,
                                front,
                                backdrop,
                              ),
                            ),
                          ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Rect _cover(Rect to, double t, double beyond) =>
      Rect.lerp(widget.origin.cover, to, t)!.inflate(beyond * to.width * .5);

  /// A la derecha de la carátula; con la letra, solo su borde, para poder desplazarla.
  static Rect _volumeZone(
    SkinPlan plan,
    Size size,
    EdgeInsets safe,
    double words,
  ) {
    final top = safe.top + SkinPlan.bar;
    final area = words > .5 ? plan.lyrics : plan.art;
    return Rect.fromLTRB(
      words > .5 ? area.right - 16 : area.right - area.width / 3,
      max(area.top, top),
      min(area.right + 24, size.width),
      area.bottom,
    );
  }

  Widget _stack(
    Size size,
    PlayerSkin skin,
    SkinPlan plan,
    double words,
    Track track,
    Widget? behind,
    Widget front,
    Widget backdrop,
  ) {
    // Con rebote se pasa un poco del final: lo notan la carátula y la tarjeta, no el resto.
    final t = _open.value.clamp(0.0, 1.0);
    final beyond = Motion.bounces ? _open.value - t : 0.0;
    final origin = widget.origin;
    final line = AppTheme.current.border;
    // Primero se va lo pequeño y luego entra lo grande: nunca se leen los dos a la vez.
    final small = origin.mini ? (1 - t * 8).clamp(0.0, 1.0) : 0.0;
    final large = ((t - .3) / .7).clamp(0.0, 1.0);
    // Con la letra, la carátula se aparta.
    final cover = Rect.lerp(plan.cover, plan.small, words)!;
    final radius = lerpDouble(plan.radius, plan.smallRadius, words)!;
    final card = Rect.lerp(
      origin.card,
      Offset.zero & size,
      t,
    )!.shift(Offset(0, origin.mini ? max(0, -beyond) * 60 : 0));
    // Con su tamaño final desde el principio: no se recoloca al crecer.
    Widget full(Widget child) => Positioned.fill(
      child: IgnorePointer(
        ignoring: t < .9,
        child: Opacity(
          opacity: large,
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minWidth: size.width,
            maxWidth: size.width,
            minHeight: size.height,
            maxHeight: size.height,
            child: child,
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned.fromRect(
          rect: card,
          child: Material(
            color: Color.lerp(
              origin.mini ? Tones.mini(track.color) : Tones.deep(track.color),
              Tones.stage(track.color),
              (t * 3).clamp(0, 1),
            ),
            // Por defecto, el redondeo iría por detrás del dedo.
            animationDuration: Duration.zero,
            shape: RoundedRectangleBorder(
              // Redonda casi todo el camino: solo es recta al llegar arriba.
              borderRadius: BorderRadius.circular(
                origin.radius * ((1 - t) * 4).clamp(0, 1),
              ),
              side: line == 0 || t == 1
                  ? BorderSide.none
                  : BorderSide(color: Tones.line, width: line * (1 - t)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                if (t > 0)
                  Positioned.fill(
                    child: Opacity(
                      opacity: origin.mini ? t.clamp(0, 1) : 1,
                      child: backdrop,
                    ),
                  ),
                if (t > 0 && behind != null) full(behind),
                if (small > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: MiniPlayer.height,
                    child: Opacity(
                      opacity: small,
                      child: Semantics(
                        button: true,
                        label: 'Abrir reproductor',
                        child: InkWell(
                          onTap: open,
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.7,
                            child: const MiniPlayer(),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned.fromRect(
                  key: const ValueKey('caratula'),
                  rect: _cover(
                    cover,
                    t,
                    max(0, beyond),
                  ).shift(t > 0 ? -card.topLeft : -origin.card.topLeft),
                  child: IgnorePointer(
                    ignoring: t < .9 || words > .5,
                    child: skin.cover(
                      _TravelingCover(
                        track: track,
                        // En los estilos con carcasa propia, el borde se queda en la tarjeta.
                        border: skin.framed ? line * (1 - t) : line,
                        radius: lerpDouble(
                          coverCorner(
                            origin.mini ? 16 : 28,
                            origin.cover.width,
                          ),
                          radius,
                          t,
                        )!,
                        decoded: plan.cover.longestSide,
                        rest: skin.coverRests ? t * (1 - words) : 0,
                      ),
                      t,
                    ),
                  ),
                ),
                if (t > 0) full(front),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// La carátula grande: se desliza para cambiar de canción.
class _TravelingCover extends StatelessWidget {
  const _TravelingCover({
    required this.track,
    required this.border,
    required this.radius,
    required this.decoded,
    required this.rest,
  });

  final Track track;
  final double border;
  final double radius;
  final double decoded;

  /// Cuánto se encoge en pausa, de 0 a 1.
  final double rest;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return SongSwipe(
      width: decoded,
      child: AnimatedScale(
        scale: player.playing ? 1 : 1 - .1 * rest.clamp(0, 1),
        duration: Motion.of(context, Motion.calm),
        curve: Motion.curve,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.calm),
          layoutBuilder: (current, previous) =>
              Stack(fit: StackFit.expand, children: [...previous, ?current]),
          child: Cover(
            track.cover,
            key: ValueKey(track.cover),
            radius: radius,
            border: border,
            decoded: decoded,
          ),
        ),
      ),
    );
  }
}
