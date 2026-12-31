import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../library/sections.dart';
import '../theme/app_theme.dart';
import '../theme/tones.dart';
import 'controls.dart';
import 'queue_list.dart';
import 'volume_controls.dart';

/// Contenido de la tarjeta flotante. La carátula y el fondo los pone [PlayerSheet].
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  static const height = 72.0;
  static double get radius =>
      AppTheme.current.miniShape == BarShape.full ? 0 : curved(28);

  /// La carátula, contada desde la esquina de la tarjeta.
  static const cover = Rect.fromLTWH(12, 12, 48, 48);

  /// Lo que se escribe encima.
  static Shade inkOf(int? rgb) => switch (AppTheme.current.mini) {
    final color? => Shade.block(color),
    null => Shade.song(rgb, on: Tones.deep(rgb)),
  };

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final track = player.current;
        if (track == null) return const SizedBox();
        final roomy = isWide(context);
        final theme = AppTheme.current;
        final ink = inkOf(track.color);
        // Con un acento propio, el título dice que es lo que suena, como en las listas.
        final marked =
            theme.mini == null &&
            theme.accent != null &&
            !theme.tint &&
            Tones.contrast(ink.accent, ink.ground) >= 4.5;
        return ShadeBlock(
          ink: ink,
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(left: cover.right + 12, right: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Texts.row.copyWith(
                              fontWeight: FontWeight.w600,
                              color: marked ? ink.accent : ink.text,
                            ),
                          ),
                          if (track.artist.isNotEmpty)
                            Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Texts.detail.copyWith(color: ink.muted),
                            ),
                        ],
                      ),
                    ),
                    if (roomy) ...[
                      if (theme.shows(Part.like)) const LikeButton(),
                      if (theme.shows(Part.shuffle)) const ShuffleButton(),
                    ],
                    IconButton(
                      tooltip: 'Anterior',
                      color: ink.text,
                      onPressed: player.previous,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    // Sobre un color propio, el botón es lo que más destaca.
                    if (theme.mini != null)
                      const PlayButton(size: 48)
                    else
                      IconButton(
                        tooltip: player.playing ? 'Pausar' : 'Reproducir',
                        color: ink.text,
                        onPressed: player.toggle,
                        iconSize: 32,
                        icon: Icon(
                          player.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                    IconButton(
                      tooltip: 'Siguiente',
                      color: ink.text,
                      onPressed: player.next,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                    if (roomy) ...[
                      if (theme.shows(Part.repeat)) const RepeatButton(),
                      IconButton(
                        tooltip: 'Cola',
                        color: ink.text,
                        onPressed: () => showQueue(context),
                        icon: const Icon(Icons.queue_music_rounded),
                      ),
                      if (Scope.of(context).volume.own) const VolumeButton(),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: radius,
                right: radius,
                bottom: theme.border,
                child: ExcludeSemantics(
                  child: ValueListenableBuilder(
                    valueListenable: player.position,
                    builder: (_, position, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: track.durationMs == 0
                          ? 0
                          : (position.inMilliseconds / track.durationMs).clamp(
                              0,
                              1,
                            ),
                      child: SizedBox(
                        height: 3,
                        child: ColoredBox(color: ink.accent),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
