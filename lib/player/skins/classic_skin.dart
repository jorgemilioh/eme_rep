import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../app/words.dart';
import '../../theme/app_theme.dart';
import '../../theme/tones.dart';
import '../controls.dart';
import '../player_model.dart';
import '../queue_list.dart';
import 'player_skin.dart';

/// Una pantalla y una rueda: girarla recorre la canción, y sus cuatro lados son botones.
class ClassicSkin extends PlayerSkin {
  const ClassicSkin();

  @override
  String get id => 'clasico';
  @override
  String get name => 'Clásico';
  @override
  bool get framed => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) => _Plan(size, safe);

  @override
  Widget behind(SkinPlan plan, double lyrics) => _Body(plan as _Plan);

  @override
  Widget front(SkinPlan plan, double lyrics) => _Front(plan as _Plan, lyrics);
}

class _Plan extends SkinPlan {
  _Plan._({
    required super.art,
    required super.cover,
    required super.controls,
    required this.words,
    required super.lyrics,
    required super.small,
    required this.wordsStay,
    required super.hold,
  }) : super(radius: coverCorner(16, 200), lyricsSize: 20);

  factory _Plan(Size size, EdgeInsets safe) {
    final top = safe.top + SkinPlan.bar;
    final bottom = size.height - safe.bottom - 24;
    final Rect screen;
    final Rect wheel;
    if (size.width > size.height) {
      final middle = size.width / 2;
      final width = min(middle - safe.left - 48, 480.0);
      final height = min(bottom - top, width * 1.15);
      screen = Rect.fromLTWH(
        middle - 24 - width,
        (top + bottom - height) / 2,
        width,
        height,
      );
      final side = min(min(bottom - top, middle - safe.right - 48), 380.0);
      wheel = Rect.fromLTWH(
        middle + 24 + (width - side) / 2,
        (top + bottom - side) / 2,
        side,
        side,
      );
    } else {
      final width = min(size.width - 48, 520.0);
      final side = min(min(width - 24, 380.0), (bottom - top) * .46);
      wheel = Rect.fromLTWH((size.width - side) / 2, bottom - side, side, side);
      screen = Rect.fromLTRB(
        (size.width - width) / 2,
        top,
        (size.width + width) / 2,
        wheel.top - 32,
      );
    }
    final inside = screen.deflate(16);
    final Rect cover;
    final Rect words;
    final tall = inside.height >= 300;
    if (tall) {
      // A lo ancho de la pantalla, aunque recorte un poco la carátula.
      cover = Rect.fromLTRB(
        inside.left,
        inside.top,
        inside.right,
        inside.bottom - _words - 12,
      );
      words = Rect.fromLTRB(
        inside.left,
        cover.bottom + 12,
        inside.right,
        inside.bottom,
      );
    } else {
      // Pantalla baja: la carátula a un lado.
      final side = max(48.0, min(inside.height, inside.width * .42));
      cover = Rect.fromLTWH(
        inside.left,
        inside.center.dy - side / 2,
        side,
        side,
      );
      words = Rect.fromLTRB(
        cover.right + 16,
        inside.top,
        inside.right,
        inside.bottom,
      );
    }
    return _Plan._(
      art: screen,
      cover: cover,
      controls: wheel,
      words: words,
      // En una pantalla baja la letra la ocupa entera.
      lyrics: tall ? cover : inside,
      small: SkinPlan.inBar(safe),
      wordsStay: tall,
      hold: screen,
    );
  }

  static const _words = 104.0;

  /// Título y avance, dentro de la pantalla.
  final Rect words;

  /// Si siguen ahí con la letra.
  final bool wordsStay;
}

/// La carcasa, del color de la carátula, y el fondo de la pantalla.
class _Body extends StatelessWidget {
  const _Body(this.plan);

  final _Plan plan;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) => ColoredBox(
        color: Tones.stage(player.current?.color),
        child: Stack(
          children: [
            Positioned.fromRect(
              rect: plan.art,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  // Si la carcasa ya es del color del fondo, la pantalla se distingue como tarjeta.
                  color: Tones.stage(player.current?.color) == Tones.background
                      ? Tones.surface
                      : Tones.background,
                  shape: cardShape(28),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Front extends StatefulWidget {
  const _Front(this.plan, this.lyrics);

  final _Plan plan;
  final double lyrics;

  @override
  State<_Front> createState() => _FrontState();
}

class _FrontState extends State<_Front> {
  /// A dónde se irá al soltar la rueda.
  final _turning = ValueNotifier<Duration?>(null);

  @override
  void dispose() {
    _turning.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Fitted(
        rect: widget.plan.words,
        child: Opacity(
          opacity: widget.plan.wordsStay ? 1 : 1 - widget.lyrics,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const TrackHeading(compact: true),
              const SizedBox(height: 8),
              _Progress(_turning),
            ],
          ),
        ),
      ),
      Positioned.fromRect(rect: widget.plan.controls, child: _Wheel(_turning)),
    ],
  );
}

class _Progress extends StatelessWidget {
  const _Progress(this.turning);

  final ValueNotifier<Duration?> turning;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, player.position, turning]),
      builder: (context, _) {
        final total = player.total.inMilliseconds;
        final now = (turning.value ?? player.position.value).inMilliseconds;
        return Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: turning.value == null ? 4 : 8,
                width: double.infinity,
                child: ColoredBox(
                  color: Tones.text.withValues(alpha: .24),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: total == 0 ? 0 : (now / total).clamp(0, 1),
                    child: ColoredBox(
                      color: Tones.accent(player.current?.color),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(length(now), style: Texts.detail),
                Text(length(total), style: Texts.detail),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Wheel extends StatefulWidget {
  const _Wheel(this.turning);

  final ValueNotifier<Duration?> turning;

  @override
  State<_Wheel> createState() => _WheelState();
}

class _WheelState extends State<_Wheel> {
  /// Lo que avanza la canción con una vuelta entera.
  static const _perTurn = Duration(minutes: 1);

  /// Menos de esto es un toque, no un giro.
  static const _slack = pi / 24;
  static const _click = pi / 12;

  double _last = 0;
  double _turned = 0;
  int _clicks = 0;
  Duration _from = Duration.zero;

  PlayerModel get _player => Scope.of(context).player;

  double _angle(Offset at) {
    final side = context.size!.width;
    return (at - Offset(side / 2, side / 2)).direction;
  }

  void _start(DragStartDetails d) {
    _last = _angle(d.localPosition);
    _turned = 0;
    _clicks = 0;
    _from = _player.position.value;
  }

  void _update(DragUpdateDetails d) {
    final angle = _angle(d.localPosition);
    var step = angle - _last;
    if (step > pi) step -= 2 * pi;
    if (step < -pi) step += 2 * pi;
    _last = angle;
    _turned += step;
    if (widget.turning.value == null && _turned.abs() < _slack) return;
    final clicks = (_turned / _click).truncate();
    if (clicks != _clicks) {
      _clicks = clicks;
      HapticFeedback.selectionClick();
    }
    final to = _from + _perTurn * (_turned / (2 * pi));
    widget.turning.value = _clamped(to);
  }

  Duration _clamped(Duration to) {
    final total = _player.total;
    return to < Duration.zero
        ? Duration.zero
        : to > total
        ? total
        : to;
  }

  void _end(DragEndDetails _) {
    final to = widget.turning.value;
    if (to == null) return _actions[_side(_last)].onTap();
    widget.turning.value = null;
    _player.seek(to);
  }

  /// Arriba, derecha, abajo, izquierda.
  static int _side(double angle) => ((angle / (pi / 2)).round() + 5) % 4;

  List<({String label, IconData icon, Alignment at, VoidCallback onTap})>
  get _actions => [
    (
      label: 'Cola',
      icon: Icons.queue_music_rounded,
      at: const Alignment(0, -.86),
      onTap: () => showQueue(context),
    ),
    (
      label: 'Siguiente',
      icon: Icons.skip_next_rounded,
      at: const Alignment(.86, 0),
      onTap: _player.next,
    ),
    _player.queue.shuffled
        ? (
            label: 'Quitar aleatorio',
            icon: Icons.shuffle_on_rounded,
            at: const Alignment(0, .86),
            onTap: _player.toggleShuffle,
          )
        : (
            label: 'Aleatorio',
            icon: Icons.shuffle_rounded,
            at: const Alignment(0, .86),
            onTap: _player.toggleShuffle,
          ),
    (
      label: 'Anterior',
      icon: Icons.skip_previous_rounded,
      at: const Alignment(-.86, 0),
      onTap: _player.previous,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final color = player.current?.color;
        final panel = AppTheme.current.panel;
        final ink = panel == null ? Shade.song(color) : Shade.block(panel);
        final ring = panel ?? Color.lerp(ink.ground, Tones.text, .14)!;
        return LayoutBuilder(
          builder: (context, box) => Stack(
            alignment: Alignment.center,
            children: [
              // El recorte también deja fuera los toques de las esquinas.
              ClipOval(
                child: RawGestureDetector(
                  gestures: {
                    _WheelDrag:
                        GestureRecognizerFactoryWithHandlers<_WheelDrag>(
                          _WheelDrag.new,
                          (d) => d
                            ..dragStartBehavior = DragStartBehavior.down
                            ..onStart = _start
                            ..onUpdate = _update
                            ..onEnd = _end
                            ..onCancel = () => widget.turning.value = null,
                        ),
                  },
                  child: Semantics(
                    slider: true,
                    label: 'Rueda de avance',
                    value: length(player.position.value.inMilliseconds),
                    increasedValue: '10 segundos más',
                    decreasedValue: '10 segundos menos',
                    onIncrease: () => player.seek(
                      _clamped(
                        player.position.value + const Duration(seconds: 10),
                      ),
                    ),
                    onDecrease: () => player.seek(
                      _clamped(
                        player.position.value - const Duration(seconds: 10),
                      ),
                    ),
                    child: ColoredBox(
                      color: ring,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final a in _actions)
                            Align(
                              alignment: a.at,
                              child: Tooltip(
                                message: a.label,
                                child: Semantics(
                                  button: true,
                                  onTap: a.onTap,
                                  child: SizedBox.square(
                                    dimension: 48,
                                    child: Icon(
                                      a.icon,
                                      size: 28,
                                      color: ink.text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton.filled(
                tooltip: player.playing ? 'Pausar' : 'Reproducir',
                onPressed: player.toggle,
                iconSize: box.maxWidth * .16,
                style: IconButton.styleFrom(
                  fixedSize: Size.square(box.maxWidth * .4),
                  backgroundColor: ink.accent,
                  foregroundColor: ink.onAccent,
                ),
                icon: Icon(
                  player.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Se queda con el dedo desde el primer momento; si no, el giro recogería el reproductor.
class _WheelDrag extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
