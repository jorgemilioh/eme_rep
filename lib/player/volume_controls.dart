import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'volume_mark.dart';
import 'volume_model.dart';

IconData _icon(double level) => switch (level) {
  0 => Icons.volume_off_rounded,
  < .5 => Icons.volume_down_rounded,
  _ => Icons.volume_up_rounded,
};

String _percent(double level) => '${(level * 100).round()} %';

/// Lo que cambia cada paso de la rueda del ratón o del teclado.
const volumeStep = .05;

/// La rueda del ratón encima cambia el volumen.
class _Wheel extends StatelessWidget {
  const _Wheel({required this.volume, required this.child});

  final VolumeModel volume;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        volume.step(event.scrollDelta.dy < 0 ? volumeStep : -volumeStep);
      });
    },
    child: child,
  );
}

/// Silenciar y barra de volumen.
class VolumeBar extends StatelessWidget {
  const VolumeBar({super.key});

  @override
  Widget build(BuildContext context) {
    final volume = Scope.of(context).volume;
    return _Wheel(
      volume: volume,
      child: ListenableBuilder(
        listenable: volume,
        builder: (context, _) => Row(
          children: [
            IconButton(
              tooltip: volume.level == 0 ? 'Activar sonido' : 'Silenciar',
              onPressed: volume.toggleMute,
              icon: Icon(_icon(volume.level)),
            ),
            Expanded(
              child: Slider(
                value: volume.level,
                // El acento queda para la canción.
                activeColor: Tones.text,
                inactiveColor: Tones.text.withValues(alpha: .24),
                semanticFormatterCallback: (v) => 'Volumen, ${_percent(v)}',
                onChanged: (v) => volume.set(v, keep: false),
                onChangeEnd: volume.set,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Donde la barra no cabe, un botón que la abre.
class VolumeButton extends StatelessWidget {
  const VolumeButton({super.key});

  @override
  Widget build(BuildContext context) {
    final volume = Scope.of(context).volume;
    return _Wheel(
      volume: volume,
      child: MenuAnchor(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(Tones.surface),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          ),
          shape: WidgetStatePropertyAll(cardShape(28)),
        ),
        menuChildren: const [SizedBox(width: 240, child: VolumeBar())],
        builder: (context, menu, _) => ListenableBuilder(
          listenable: volume,
          builder: (context, _) => IconButton(
            tooltip: 'Volumen',
            color: ShadeBlock.textOf(context),
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: Icon(_icon(volume.level)),
          ),
        ),
      ),
    );
  }
}

/// Deslizar el dedo arriba o abajo dentro de [zone] cambia el volumen; lo demás pasa de largo.
class VolumeGesture extends StatefulWidget {
  const VolumeGesture({super.key, required this.zone, required this.shown});

  final Rect zone;

  /// Centro del aviso con el nivel.
  final Offset shown;

  @override
  State<VolumeGesture> createState() => _VolumeGestureState();
}

class _VolumeGestureState extends State<VolumeGesture> {
  /// Lo que recorre el dedo de silencio a tope.
  static const _travel = 280.0;

  /// El volumen al empezar, cuando se sabe.
  double? _from;
  double _moved = 0;
  bool _touching = false;
  bool _seen = false;
  Timer? _leaving;

  VolumeModel get _volume => Scope.of(context).volume;

  Future<void> _start(DragStartDetails _) async {
    _leaving?.cancel();
    _touching = true;
    _from = null;
    _moved = 0;
    if (!await _volume.refresh() || !mounted || !_touching) return;
    _from = _volume.level;
    setState(() => _seen = true);
    _apply();
  }

  void _update(DragUpdateDetails d) {
    _moved -= (d.primaryDelta ?? 0) / _travel;
    _apply();
  }

  void _apply() {
    final from = _from;
    if (from == null) return;
    final to = (from + _moved).clamp(0.0, 1.0);
    // Pasarse del tope no obliga a deshacer lo de más.
    _moved = to - from;
    if (to != _volume.level) unawaited(_volume.set(to, keep: false));
  }

  void _end() {
    _touching = false;
    if (_from == null) return;
    unawaited(_volume.set(_volume.level));
    _leaving = Timer(const Duration(milliseconds: 700), () {
      setState(() => _seen = false);
    });
  }

  @override
  void dispose() {
    _leaving?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final volume = _volume;
    return Stack(
      children: [
        Positioned.fromRect(
          rect: widget.zone,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            // Con el ratón está la barra.
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
            },
            onVerticalDragStart: _start,
            onVerticalDragUpdate: _update,
            onVerticalDragEnd: (_) => _end(),
            onVerticalDragCancel: _end,
          ),
        ),
        Positioned.fromRect(
          rect: Rect.fromCenter(
            center: widget.shown,
            width: VolumeMark.size.width,
            height: VolumeMark.size.height,
          ),
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _seen ? 1 : 0,
              duration: Motion.of(context, Motion.quick),
              child: ListenableBuilder(
                listenable: volume,
                builder: (_, _) => VolumeMark(volume.level),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
