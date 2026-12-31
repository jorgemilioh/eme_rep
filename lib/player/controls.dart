import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../app/words.dart';
import '../library/library_model.dart';
import '../theme/app_theme.dart';
import '../theme/tones.dart';
import 'play_queue.dart';
import 'player_model.dart';

/// Se vuelve a pintar con lo que suena y con las favoritas, esté donde esté.
class _Live extends StatelessWidget {
  const _Live(this.builder);

  final Widget Function(PlayerModel player, LibraryModel library, Shade ink)
  builder;

  @override
  Widget build(BuildContext context) {
    final Scope(:library, :player) = Scope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([player, library]),
      builder: (context, _) =>
          builder(player, library, Shade.of(context, player.current?.color)),
    );
  }
}

class ShuffleButton extends StatelessWidget {
  const ShuffleButton({super.key});

  @override
  Widget build(BuildContext context) => _Live((player, _, ink) {
    final on = player.queue.shuffled;
    return IconButton(
      tooltip: on ? 'Quitar aleatorio' : 'Aleatorio',
      isSelected: on,
      color: on ? ink.accent : ink.text,
      onPressed: player.toggleShuffle,
      icon: Icon(on ? Icons.shuffle_on_rounded : Icons.shuffle_rounded),
    );
  });
}

class RepeatButton extends StatelessWidget {
  const RepeatButton({super.key});

  @override
  Widget build(BuildContext context) => _Live((player, _, ink) {
    final (label, icon) = switch (player.queue.repeat) {
      Repeat.off => ('Repetir la cola', Icons.repeat_rounded),
      Repeat.all => ('Repetir esta canción', Icons.repeat_on_rounded),
      Repeat.one => ('No repetir', Icons.repeat_one_on_rounded),
    };
    final on = player.queue.repeat != Repeat.off;
    return IconButton(
      tooltip: label,
      isSelected: on,
      color: on ? ink.accent : ink.text,
      onPressed: player.cycleRepeat,
      icon: Icon(icon),
    );
  });
}

class LikeButton extends StatelessWidget {
  const LikeButton({super.key});

  @override
  Widget build(BuildContext context) => _Live((player, library, ink) {
    final track = player.current;
    final liked = track != null && library.isLiked(track);
    return IconButton(
      tooltip: liked ? 'Quitar de favoritas' : 'Añadir a favoritas',
      isSelected: liked,
      color: liked ? ink.accent : ink.text,
      onPressed: track == null ? null : () => library.toggleLike(track),
      icon: Icon(
        liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      ),
    );
  });
}

/// Barra de avance con los tiempos. Mientras se arrastra manda el dedo.
class SeekBar extends StatefulWidget {
  const SeekBar({super.key});

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: Listenable.merge([player.position, player.engine.duration]),
      builder: (context, _) {
        final track = player.current;
        final total = player.total.inMilliseconds;
        final now = (_dragged ?? player.position.value.inMilliseconds)
            .clamp(0, total)
            .toDouble();
        final ink = Shade.of(context, track?.color);
        final time = Texts.detail.copyWith(color: ink.muted);
        final AppTheme(:barHeight, :shows) = AppTheme.current;
        return Row(
          children: [
            if (shows(Part.times)) Text(length(now.round()), style: time),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(trackHeight: barHeight),
                child: Slider(
                  value: now,
                  max: total.toDouble(),
                  activeColor: ink.accent,
                  inactiveColor: ink.rest,
                  semanticFormatterCallback: (v) => length(v.round()),
                  onChanged: total == 0
                      ? null
                      : (v) => setState(() => _dragged = v),
                  onChangeEnd: (v) {
                    player.seek(Duration(milliseconds: v.round()));
                    setState(() => _dragged = null);
                  },
                ),
              ),
            ),
            if (shows(Part.times)) Text(length(total), style: time),
          ],
        );
      },
    );
  }
}

/// Título, artista y favorita.
class TrackHeading extends StatelessWidget {
  const TrackHeading({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) => _Live((player, _, ink) {
    final track = player.current;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track?.title ?? '',
                maxLines: compact ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: Texts.title.copyWith(
                  fontSize: compact ? 20 : 26,
                  color: Tones.titlesOn(ink.ground),
                ),
              ),
              if (track != null && track.artist.isNotEmpty)
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Texts.row.copyWith(color: ink.muted),
                ),
            ],
          ),
        ),
        if (AppTheme.current.shows(Part.like)) const LikeButton(),
      ],
    );
  });
}

/// Aleatorio, anterior, reproducir, siguiente y repetir.
class Transport extends StatelessWidget {
  const Transport({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) => _Live((player, _, ink) {
    final play = compact ? 56.0 : 72.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (AppTheme.current.shows(Part.shuffle)) const ShuffleButton(),
        IconButton(
          tooltip: 'Anterior',
          color: ink.text,
          onPressed: player.previous,
          iconSize: compact ? 28 : 36,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        PlayButton(size: play),
        IconButton(
          tooltip: 'Siguiente',
          color: ink.text,
          onPressed: player.next,
          iconSize: compact ? 28 : 36,
          icon: const Icon(Icons.skip_next_rounded),
        ),
        if (AppTheme.current.shows(Part.repeat)) const RepeatButton(),
      ],
    );
  });
}

/// El botón de lo que suena, con la forma que diga el tema.
class PlayButton extends StatelessWidget {
  const PlayButton({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => _Live((player, _, ink) {
    final shape = playBorder(size);
    final icon = Icon(
      player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
    );
    return IconButton(
      tooltip: player.playing ? 'Pausar' : 'Reproducir',
      onPressed: player.toggle,
      iconSize: size * (shape == null ? .85 : .55),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        backgroundColor: shape == null ? null : ink.accent,
        foregroundColor: shape == null ? ink.accent : ink.onAccent,
        shape: shape,
      ),
      icon: icon,
    );
  });
}

/// Los mandos, en la tarjeta de color que les ponga el tema.
class ControlPanel extends StatelessWidget {
  const ControlPanel({super.key, required this.child, this.radius = 28});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final color = AppTheme.current.panel;
    if (color == null) return child;
    return ShadeBlock(
      ink: Shade.block(color),
      child: Material(
        color: color,
        shape: cardShape(radius),
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    );
  }
}
