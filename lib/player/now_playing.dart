import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../library/cover.dart';
import '../library/sections.dart' show isWide;
import '../library/tracks_menu.dart';
import '../lyrics/lyrics_edit_page.dart';
import '../lyrics/lyrics_search.dart';
import '../lyrics/lyrics_sheets.dart';
import '../src/rust/api/library.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'controls.dart';
import 'queue_list.dart';
import 'skins/skin_picker.dart';
import 'speed_controls.dart';
import 'volume_controls.dart';

/// La carátula desenfocada, ya calculada al escanear, oscurecida para leer encima.
class Backdrop extends StatelessWidget {
  const Backdrop(this.track, {super.key, this.onCard = false});

  final Track track;

  /// Si va en el panel lateral, que es una tarjeta, y no a pantalla completa.
  final bool onCard;

  @override
  Widget build(BuildContext context) {
    final color = onCard ? Tones.deep(track.color) : Tones.stage(track.color);
    final seen = AppTheme.current.backdrop;
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.calm * 2),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: track.cover == null || seen == 0
          ? ColoredBox(key: ValueKey(color), color: color)
          : Image.file(
              File(
                '${Scope.of(context).library.coversDir}/${track.cover}_b.jpg',
              ),
              key: ValueKey(track.cover),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              opacity: AlwaysStoppedAnimation(seen),
              color: Tones.veil.withValues(alpha: Tones.light ? .74 : .65),
              colorBlendMode: BlendMode.srcATop,
              errorBuilder: (_, _, _) => ColoredBox(color: color),
            ),
    );
  }
}

/// Los botones de arriba del reproductor grande, iguales en todos los estilos.
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final Scope(:player, :lyrics, :volume) = Scope.of(context);
    return Row(
      children: [
        IconButton(
          tooltip: 'Cerrar reproductor',
          onPressed: onClose,
          iconSize: 32,
          icon: const Icon(Icons.expand_more_rounded),
        ),
        const Spacer(),
        const SpeedChip(),
        if (volume.own)
          if (isWide(context))
            const SizedBox(width: 200, child: VolumeBar())
          else
            const VolumeButton(),
        const LyricsButton(),
        IconButton(
          tooltip: 'Cambiar de reproductor',
          onPressed: () => showSkinPicker(context),
          icon: const Icon(Icons.view_carousel_rounded),
        ),
        IconButton(
          tooltip: 'Más opciones',
          onPressed: () {
            final track = player.current;
            if (track == null) return;
            showTracksMenu(
              context,
              title: track.title,
              tracks: () async => [track],
              single: track,
              extra: [
                (
                  icon: Icons.speed_rounded,
                  label: 'Velocidad',
                  onTap: () => showSpeed(context),
                ),
                if (lyrics.lyrics?.synced ?? false)
                  (
                    icon: Icons.timer_outlined,
                    label: 'Ajustar los tiempos de la letra',
                    onTap: () => showLyricsDelay(context),
                  ),
                // Las del usuario que ya siguen la canción mandan sobre las de fuera.
                if (lyrics.lyrics case final l?
                    when !l.own && (l.online || !l.synced))
                  (
                    icon: Icons.travel_explore_rounded,
                    label: 'Buscar otra letra',
                    onTap: () => showLyricsSearch(context, track),
                  ),
                if (lyrics.lyrics?.online ?? false)
                  (
                    icon: Icons.speaker_notes_off_rounded,
                    label: 'Quitar la letra de Internet',
                    onTap: () => lyrics.removeOnline(track),
                  ),
                (
                  icon: Icons.edit_note_rounded,
                  label: lyrics.lyrics == null
                      ? 'Poner la letra'
                      : 'Editar la letra',
                  onTap: () => showLyricsEdit(context, track),
                ),
                if (lyrics.lyrics?.own ?? false)
                  (
                    icon: Icons.speaker_notes_off_rounded,
                    label: 'Quitar la letra que pusiste',
                    onTap: () => lyrics.removeOwn(track),
                  ),
              ],
            );
          },
          icon: const Icon(Icons.more_vert_rounded),
        ),
      ],
    );
  }
}

/// Panel fijo de las ventanas anchas: lo que suena y la cola.
class NowPanel extends StatelessWidget {
  const NowPanel({super.key, required this.cover, required this.onExpand});

  static const width = 340.0;

  /// Lado de la carátula.
  static double coverSide(double height) =>
      (height * .36).clamp(120.0, width - 40);

  final double cover;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final Scope(:player, :volume) = Scope.of(context);
    // En una ventana baja, la barra le quitaría el sitio a la cola.
    final tall = MediaQuery.sizeOf(context).height >= 640;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final track = player.current;
        if (track == null) return const SizedBox();
        return Material(
          color: Tones.deep(track.color),
          shape: cardShape(32),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(child: Backdrop(track, onCard: true)),
              Column(
                children: [
                  const SizedBox(height: 20),
                  Tooltip(
                    message: 'Ampliar reproductor',
                    child: Semantics(
                      button: true,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: onExpand,
                          child: Cover(
                            track.cover,
                            size: cover,
                            radius: coverCorner(28, cover),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
                    child: Row(
                      children: [
                        const Expanded(child: TrackHeading(compact: true)),
                        const SpeedChip(),
                        if (volume.own && !tall) const VolumeButton(),
                      ],
                    ),
                  ),
                  if (AppTheme.current.panel == null) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20),
                      child: SeekBar(),
                    ),
                    const Transport(compact: true),
                  ] else
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: ControlPanel(
                        radius: 24,
                        child: Column(
                          children: [SeekBar(), Transport(compact: true)],
                        ),
                      ),
                    ),
                  if (volume.own && tall)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 4, 20, 0),
                      child: VolumeBar(),
                    ),
                  const SizedBox(height: 12),
                  const Expanded(
                    child: QueueList(padding: EdgeInsets.fromLTRB(8, 0, 8, 12)),
                  ),
                ],
              ),
              SpeedGesture(
                zone: Rect.fromLTWH((width - cover) / 2, 20, cover, cover),
                shown: Offset(width / 2, 20 + cover / 2),
              ),
            ],
          ),
        );
      },
    );
  }
}
