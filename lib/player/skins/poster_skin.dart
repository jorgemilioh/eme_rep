import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tones.dart';
import '../controls.dart';
import '../queue_list.dart';
import 'player_skin.dart';

/// La carátula llena la pantalla y el título manda.
class PosterSkin extends PlayerSkin {
  const PosterSkin();

  @override
  String get id => 'poster';
  @override
  String get name => 'Póster';
  @override
  bool get framed => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final all = Offset.zero & size;
    final landscape = size.width > size.height;
    final width = landscape
        ? min(size.width / 2 - safe.left - 48, 640.0)
        : min(size.width - safe.horizontal - 48, 640.0);
    final top = safe.top + SkinPlan.bar;
    final left = safe.left + 24;
    return SkinPlan(
      art: all,
      cover: all,
      radius: 0,
      controls: Rect.fromLTRB(
        left,
        top,
        left + width,
        size.height - safe.bottom - 24,
      ),
      lyrics: landscape
          ? Rect.fromLTRB(
              size.width / 2 + 24,
              top,
              size.width - safe.right - 24,
              size.height - safe.bottom - 24,
            )
          : Rect.fromLTRB(
              left,
              top + 8,
              left + width,
              size.height -
                  safe.bottom -
                  24 -
                  (AppTheme.current.panel == null ? 232 : 256),
            ),
      lyricsSize: width >= 480 ? 36 : 30,
      // La carátula sigue de fondo.
      small: all,
      smallRadius: 0,
      // Encima del título, que es lo que queda de imagen.
      hold: Rect.fromLTRB(
        0,
        top,
        size.width,
        max(top + 120, size.height - safe.bottom - 400),
      ),
    );
  }

  @override
  Widget front(SkinPlan plan, double lyrics) => _Front(plan, lyrics);
}

class _Front extends StatelessWidget {
  const _Front(this.plan, this.lyrics);

  final SkinPlan plan;
  final double lyrics;

  static Widget _shadow(List<Color> colors, {List<double>? stops}) =>
      IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: stops,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final track = player.current;
        final deep = Tones.stage(track?.color);
        // Oscurece lo justo para leer sobre cualquier carátula.
        final shade = Color.lerp(deep, Tones.veil, .5)!;
        return Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: SkinPlan.bar * 2,
              child: _shadow([
                shade.withValues(alpha: .7),
                shade.withValues(alpha: 0),
              ]),
            ),
            Positioned.fill(
              child: _shadow(
                [
                  shade.withValues(alpha: 0),
                  shade.withValues(alpha: .86),
                  shade.withValues(alpha: .96),
                ],
                // Empieza encima del título, sea cual sea el alto.
                stops: [
                  (1 - 480 / plan.art.height).clamp(0, 1),
                  (1 - 260 / plan.art.height).clamp(0, 1),
                  1,
                ],
              ),
            ),
            // La letra se lee sobre cualquier carátula.
            if (lyrics > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: shade.withValues(alpha: .78 * lyrics),
                  ),
                ),
              ),
            Fitted(
              rect: plan.controls,
              alignment: Alignment.bottomLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track?.title ?? '',
                    maxLines: lyrics > .5 ? 1 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: Texts.title.copyWith(
                      fontSize: lerpDouble(
                        (plan.controls.width * .15).clamp(40.0, 72.0),
                        32,
                        lyrics,
                      ),
                      height: 1.02,
                      letterSpacing: -1.6,
                      fontWeight: FontWeight.w800,
                      color: Tones.titlesOn(shade),
                    ),
                  ),
                  if (track != null && track.artist.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Texts.row.copyWith(
                          fontSize: 20,
                          color: Tones.mutedOn(deep),
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  const ControlPanel(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [SeekBar(), SizedBox(height: 4), _Buttons()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons();

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final theme = AppTheme.current;
        final ink = Shade.of(context, player.current?.color);
        // Sin una tarjeta ni una forma elegida, basta con el dibujo.
        final plain = theme.panel == null && theme.playShape == PlayShape.theme;
        return Row(
          children: [
            IconButton(
              tooltip: 'Anterior',
              color: ink.text,
              onPressed: player.previous,
              iconSize: 36,
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            if (plain)
              IconButton(
                tooltip: player.playing ? 'Pausar' : 'Reproducir',
                color: ink.text,
                onPressed: player.toggle,
                iconSize: 56,
                icon: Icon(
                  player.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              )
            else
              const PlayButton(size: 64),
            IconButton(
              tooltip: 'Siguiente',
              color: ink.text,
              onPressed: player.next,
              iconSize: 36,
              icon: const Icon(Icons.skip_next_rounded),
            ),
            const Spacer(),
            if (theme.shows(Part.like)) const LikeButton(),
            IconButton(
              tooltip: 'Cola',
              color: ink.text,
              onPressed: () => showQueue(context),
              icon: const Icon(Icons.queue_music_rounded),
            ),
          ],
        );
      },
    );
  }
}
