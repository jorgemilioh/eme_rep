import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/settings.dart';
import '../../theme/app_theme.dart';
import '../../theme/motion.dart';
import '../../theme/tones.dart';
import '../controls.dart';
import '../player_model.dart';
import '../queue_list.dart';
import 'cassette_skin.dart';
import 'classic_skin.dart';
import 'cover_skin.dart';
import 'disc_skin.dart';
import 'minimal_skin.dart';
import 'poster_skin.dart';
import 'radio_skin.dart';
import 'vinyl_skin.dart';

/// Un estilo de reproductor grande. Para añadir otro: un archivo nuevo y una línea en [all].
///
/// La carátula no la dibuja el estilo: viaja desde el mini reproductor hasta [SkinPlan.cover].
abstract class PlayerSkin {
  const PlayerSkin();

  static const List<PlayerSkin> all = [
    CoverSkin(),
    PosterSkin(),
    VinylSkin(),
    CassetteSkin(),
    DiscSkin(),
    RadioSkin(),
    MinimalSkin(),
    ClassicSkin(),
  ];

  static const _key = 'reproductor';
  static const _pinKey = 'reproductorFijo';

  /// El elegido a mano; si no manda, el del tema.
  static PlayerSkin of(Settings settings) {
    final mine = settings[_key];
    final asked = (settings[_pinKey] ?? '').isNotEmpty
        ? mine
        : AppTheme.current.player ?? mine;
    return all.firstWhere((s) => s.id == asked, orElse: () => all.first);
  }

  static PlayerSkin? named(String? id) =>
      all.where((s) => s.id == id).firstOrNull;

  /// Si ningún tema lo cambia.
  static bool pinned(Settings settings) => settings[_pinKey] == 'siempre';

  /// Con [pin], para siempre; si no, hasta que se ponga otro tema.
  Future<void> choose(Settings settings, {bool pin = false}) async {
    await settings.set(_pinKey, pin ? 'siempre' : 'tema');
    await settings.set(_key, id);
  }

  /// Se ha puesto un tema: su reproductor manda sobre el que se eligió de paso.
  static Future<void> yieldTo(Settings settings) async {
    if (!pinned(settings)) await settings.set(_pinKey, '');
  }

  /// Se guarda en los ajustes: no debe cambiar.
  String get id;
  String get name;

  /// Si la carátula se encoge en pausa.
  bool get coverRests => false;

  /// Si la carátula va dentro de un dibujo, que ya le da su forma y su borde.
  bool get framed => false;

  SkinPlan plan(Size size, EdgeInsets safe);

  /// Lo que va debajo de la carátula, a pantalla completa. [lyrics] va de 0 a 1 al salir la letra.
  Widget? behind(SkinPlan plan, double lyrics) => null;

  /// Cambia la carátula; [open] va de 0, recogido, a 1.
  Widget cover(Widget child, double open) => child;

  /// Textos y controles, a pantalla completa.
  Widget front(SkinPlan plan, double lyrics);
}

/// Dónde va cada cosa.
class SkinPlan {
  SkinPlan({
    required this.art,
    required this.cover,
    required this.radius,
    required this.controls,
    required this.lyrics,
    this.lyricsSize = 26,
    required this.small,
    double? smallRadius,
    Rect? hold,
  }) : smallRadius = smallRadius ?? coverCorner(12, 40),
       hold = hold ?? art;

  /// Un cuadrado para la imagen y los controles debajo o, en horizontal, al lado.
  factory SkinPlan.split(Size size, EdgeInsets safe) {
    final Rect art;
    final Rect controls;
    final Rect lyrics;
    if (size.width > size.height) {
      final side = min(
        size.height - safe.vertical - bar * 2,
        size.width * .42,
      ).clamp(96.0, 640.0);
      art = Rect.fromLTWH(
        max(safe.left + 24, size.width / 2 - side - 24),
        (size.height - side) / 2,
        side,
        side,
      );
      final left = art.right + 48;
      controls = Rect.fromLTRB(
        left,
        safe.top,
        min(size.width - safe.right - 24, left + 480),
        size.height - safe.bottom,
      );
      lyrics = Rect.fromLTRB(
        art.left,
        safe.top + bar + 8,
        art.right,
        size.height - safe.bottom - 16,
      );
    } else {
      final side = min(
        size.width - 48,
        size.height - safe.vertical - bar - _below,
      ).clamp(96.0, 560.0);
      art = Rect.fromLTWH((size.width - side) / 2, safe.top + bar, side, side);
      final width = min(size.width - 48, 560.0);
      controls = Rect.fromLTWH(
        (size.width - width) / 2,
        art.bottom,
        width,
        size.height - safe.bottom - art.bottom,
      );
      lyrics = Rect.fromLTRB(
        controls.left,
        safe.top + bar + 8,
        controls.right,
        // Los controles quedan centrados en su hueco: la letra aprovecha lo que sobra.
        art.bottom + max(0, (controls.height - _below) / 2),
      );
    }
    return SkinPlan(
      art: art,
      cover: art,
      radius: coverCorner(36, art.width),
      controls: controls,
      lyrics: lyrics,
      lyricsSize: lyrics.width >= 480 ? 32 : 26,
      small: inBar(safe),
    );
  }

  /// Alto de los botones de arriba.
  static const bar = 64.0;

  /// Lo que piden los controles; con su tarjeta, algo más.
  static double get _below => AppTheme.current.panel == null ? 344 : 368;

  final Rect art;
  final Rect cover;
  final double radius;
  final Rect controls;

  /// Donde mantener pulsado cambia la velocidad.
  final Rect hold;

  /// Dónde se lee la letra y a dónde se aparta la carátula para dejarle sitio.
  final Rect lyrics;
  final double lyricsSize;
  final Rect small;
  final double smallRadius;

  /// Arriba, junto al botón de cerrar.
  static Rect inBar(EdgeInsets safe) =>
      Rect.fromLTWH(safe.left + 68, safe.top + 12, 40, 40);
}

/// Contenido que en una ventana muy baja encoge, en lugar de cortarse.
class Fitted extends StatelessWidget {
  const Fitted({
    super.key,
    required this.rect,
    this.alignment = Alignment.center,
    required this.child,
  });

  final Rect rect;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned.fromRect(
    rect: rect,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: SizedBox(width: rect.width, child: child),
    ),
  );
}

/// Los controles de siempre, que comparten casi todos los estilos.
class StandardControls extends StatelessWidget {
  const StandardControls(this.plan, {super.key, this.heading = true});

  final SkinPlan plan;

  /// Con el título y el artista.
  final bool heading;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.current;
    final paneled = theme.panel != null;
    final at = plan.controls;
    return Stack(
      children: [
        Fitted(
          // La tarjeta sobresale a los lados: los mandos quedan alineados con el título.
          rect: paneled
              ? Rect.fromLTRB(at.left - 12, at.top, at.right + 12, at.bottom)
              : at,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (heading) ...[
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: paneled ? 12 : 0),
                  child: const TrackHeading(),
                ),
                const SizedBox(height: 16),
              ],
              ControlPanel(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SeekBar(),
                    const SizedBox(height: 8),
                    const Transport(),
                    if (theme.shows(Part.next)) ...[
                      SizedBox(height: paneled ? 8 : 16),
                      const UpNext(),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Marca el ritmo de lo que se mueve mientras suena: ruedas, discos. En pausa, recogido o si el
/// sistema pide menos movimiento, se para donde está y no gasta nada.
class Turning extends StatefulWidget {
  const Turning({
    super.key,
    required this.every,
    required this.seen,
    required this.builder,
  });

  /// Lo que tarda en dar una vuelta.
  final Duration every;

  /// Si se ve en pantalla.
  final bool seen;

  /// [turn] va de 0 a 1. Quien pinta escucha: aquí no se reconstruye nada.
  final Widget Function(BuildContext context, Animation<double> turn) builder;

  @override
  State<Turning> createState() => _TurningState();
}

class _TurningState extends State<Turning> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: widget.every);
  PlayerModel? _player;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _player ??= Scope.of(context).player..addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(Turning old) {
    super.didUpdateWidget(old);
    _update();
  }

  void _update() {
    final turns = _player!.playing && widget.seen && !Motion.off(context);
    if (turns == _turn.isAnimating) return;
    turns ? _turn.repeat() : _turn.stop();
  }

  @override
  void dispose() {
    _player?.removeListener(_update);
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _turn);
}

/// Una carátula redonda que gira con su disco.
class Spinning extends StatelessWidget {
  const Spinning({
    super.key,
    required this.open,
    required this.every,
    required this.child,
  });

  final double open;
  final Duration every;
  final Widget child;

  @override
  Widget build(BuildContext context) => Turning(
    every: every,
    seen: open > 0,
    builder: (_, turn) => AnimatedBuilder(
      animation: turn,
      builder: (_, child) {
        // Por el camino corto, para llegar derecha al mini reproductor.
        final part = turn.value > .5 ? turn.value - 1 : turn.value;
        return Transform.rotate(
          angle: part * 2 * pi * open.clamp(0, 1),
          child: child,
        );
      },
      child: RepaintBoundary(child: child),
    ),
  );
}

/// Los colores de los dibujos: la carcasa y sus líneas.
abstract final class Drawn {
  static Color get line => Tones.titled ? Tones.titles : Tones.text;
  static Color get body => Tones.surface;
}
