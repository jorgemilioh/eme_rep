import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'player_model.dart';

/// Como se escribe: 1×, 1,5×, 0,75×.
String speedText(double speed) {
  final text = speed == speed.roundToDouble()
      ? '${speed.round()}'
      : '$speed'.replaceFirst('.', ',');
  return '$text×';
}

/// Mantener pulsado dentro de [zone] suena a doble velocidad hasta soltar. A los lados se elige
/// otra, y arriba, hasta el candado, se queda puesta. Lo demás pasa de largo.
class SpeedGesture extends StatefulWidget {
  const SpeedGesture({super.key, required this.zone, required this.shown});

  final Rect zone;

  /// Centro del aviso.
  final Offset shown;

  @override
  State<SpeedGesture> createState() => _SpeedGestureState();
}

class _SpeedGestureState extends State<SpeedGesture> {
  static const _hold = Duration(milliseconds: 350);

  /// Lo que recorre el dedo por cada cuarto de velocidad, y hasta el candado.
  static const _perStep = 24.0;
  static const _toLock = 72.0;

  /// Mientras se mantiene pulsado.
  bool _held = false;

  /// Si ya se ha dejado puesta con este gesto.
  bool _locked = false;

  /// Lo que falta para el candado, de 0 a 1.
  double _near = 0;

  /// De dónde se cuenta a los lados.
  double _from = 0;
  bool _seen = false;
  double _shown = 2;
  Timer? _leaving;
  PlayerModel? _player;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _player = Scope.of(context).player;
  }

  void _start(LongPressStartDetails d) {
    final player = _player!;
    // En pausa no hay nada que acelerar.
    if (!player.playing) return;
    _leaving?.cancel();
    unawaited(HapticFeedback.mediumImpact());
    unawaited(player.setSpeed(2));
    setState(() {
      _held = _seen = true;
      _locked = false;
      _near = 0;
      _from = 0;
      _shown = 2;
    });
  }

  void _move(LongPressMoveUpdateDetails d) {
    // Ya con el candado, el dedo no la cambia al irse.
    if (!_held || _locked) return;
    final at = d.localOffsetFromOrigin;
    const slow = PlayerModel.minSpeed, fast = PlayerModel.maxSpeed;
    final wanted = 2 + ((at.dx - _from) / _perStep).round() * .25;
    final to = wanted.clamp(slow, fast);
    // Pasarse del tope no obliga a deshacer lo de más.
    if (to != wanted) _from = at.dx - (to - 2) / .25 * _perStep;
    final near = (-at.dy / _toLock).clamp(0.0, 1.0);
    if (to != _shown) {
      unawaited(HapticFeedback.selectionClick());
      unawaited(_player!.setSpeed(to));
    }
    if (near == 1) {
      unawaited(HapticFeedback.heavyImpact());
      unawaited(_player!.setSpeed(to, keep: true));
    }
    setState(() {
      _shown = to;
      _near = near;
      _locked = near == 1;
    });
  }

  void _end() {
    if (!_held) return;
    _held = false;
    unawaited(_player!.releaseSpeed());
    _leaving = Timer(Duration(milliseconds: _locked ? 700 : 150), () {
      setState(() => _seen = false);
    });
  }

  @override
  void dispose() {
    _leaving?.cancel();
    if (_held) unawaited(_player!.releaseSpeed());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fromRect(
        rect: widget.zone,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          // Si el sistema se lleva el dedo, nadie avisa de que se ha soltado.
          onPointerCancel: (_) => _end(),
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            gestures: {
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(duration: _hold),
                    (press) => press
                      ..onLongPressStart = _start
                      ..onLongPressMoveUpdate = _move
                      ..onLongPressEnd = (_) => _end(),
                  ),
            },
          ),
        ),
      ),
      Positioned.fromRect(
        rect: Rect.fromCenter(
          center: widget.shown,
          width: SpeedMark.size.width,
          height: SpeedMark.size.height,
        ),
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: _seen ? 1 : 0,
            duration: Motion.of(context, Motion.quick),
            child: SpeedMark(_shown, near: _near, locked: _locked),
          ),
        ),
      ),
    ],
  );
}

/// La velocidad mientras se mantiene pulsado, y el candado que espera arriba.
class SpeedMark extends StatelessWidget {
  const SpeedMark(this.speed, {super.key, this.near = 0, this.locked = false});

  final double speed;

  /// Cuánto falta para el candado, de 0 a 1.
  final double near;
  final bool locked;

  static const size = Size(220, 220);
  static const _white = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    // Un halo oscuro, sin caja, para verlo sobre cualquier carátula.
    decoration: const BoxDecoration(
      gradient: RadialGradient(colors: [Color(0xB3000000), Color(0x00000000)]),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Transform.translate(
          // Baja al encuentro del dedo.
          offset: Offset(0, locked ? 8 : near * 8),
          child: Icon(
            locked ? Icons.lock_rounded : Icons.lock_open_rounded,
            size: 28,
            color: _white.withValues(alpha: locked ? 1 : .6 + .4 * near),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          speedText(speed),
          textScaler: TextScaler.noScaling,
          style: Texts.title.copyWith(
            fontSize: 52,
            height: 1.1,
            color: _white,
            // Las cifras no bailan al cambiar.
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (icon, on) in [
              (Icons.chevron_left_rounded, speed > PlayerModel.minSpeed),
              (Icons.chevron_right_rounded, speed < PlayerModel.maxSpeed),
            ])
              Icon(
                icon,
                size: 28,
                color: _white.withValues(alpha: on && !locked ? 1 : .3),
              ),
          ],
        ),
      ],
    ),
  );
}

/// La velocidad que se ha dejado puesta, a la vista. Tocarla vuelve a la normal.
class SpeedChip extends StatelessWidget {
  const SpeedChip({super.key});

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ValueListenableBuilder(
      valueListenable: player.keptSpeed,
      builder: (context, speed, _) => speed == 1
          ? const SizedBox()
          : Tooltip(
              message: 'Volver a la velocidad normal',
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Tones.text,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: Texts.row.copyWith(fontWeight: FontWeight.w700),
                ),
                onPressed: () => player.setSpeed(1, keep: true),
                child: Text(speedText(speed), maxLines: 1),
              ),
            ),
    );
  }
}

/// Elegir la velocidad sin gestos.
Future<void> showSpeed(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Tones.surface,
  constraints: const BoxConstraints(maxWidth: 480),
  shape: sheetShape,
  builder: (_) => const SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.all(24),
      child: _SpeedSheet(),
    ),
  ),
);

class _SpeedSheet extends StatelessWidget {
  const _SpeedSheet();

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    const slow = PlayerModel.minSpeed, fast = PlayerModel.maxSpeed;
    return ValueListenableBuilder(
      valueListenable: player.keptSpeed,
      builder: (context, speed, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Velocidad',
                  style: Texts.row.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                speedText(speed),
                style: Texts.row.copyWith(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'También puedes mantener pulsada la carátula.',
            style: Texts.detail,
          ),
          const SizedBox(height: 12),
          Slider(
            value: speed,
            min: slow,
            max: fast,
            divisions: ((fast - slow) / .25).round(),
            inactiveColor: Tones.text.withValues(alpha: .24),
            semanticFormatterCallback: speedText,
            onChanged: (v) => player.setSpeed(v, keep: true),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Tones.text,
              minimumSize: const Size(0, 48),
            ),
            onPressed: speed == 1 ? null : () => player.setSpeed(1, keep: true),
            child: const Text('Velocidad normal'),
          ),
        ],
      ),
    );
  }
}
