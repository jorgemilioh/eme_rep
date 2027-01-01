import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// [length] hasta completar el último píxel de la pantalla.
double whole(BuildContext context, double length) =>
    _whole(length, MediaQuery.devicePixelRatioOf(context));

// Sin el resto que dejan las cuentas: 20,0000001 son 20.
double _whole(double length, double ratio) =>
    length.isFinite ? (length * ratio - .001).ceilToDouble() / ratio : length;

/// Una lista que cae siempre en píxeles enteros, quieta o deslizándose: entre dos, los bordes y las
/// letras se reparten entre ambos y se ven borrosos.
class CrispScrollView extends CustomScrollView {
  const CrispScrollView({
    super.key,
    super.controller,
    super.primary,
    super.slivers,
  });

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return super.buildViewport(context, _Crisp(offset, ratio), axisDirection, [
      for (final s in slivers) _Whole(key: s.key, ratio: ratio, child: s),
    ]);
  }
}

/// Lo que va debajo también empieza en un píxel entero, mida lo que mida esta parte.
class _Whole extends SingleChildRenderObjectWidget {
  const _Whole({super.key, required this.ratio, super.child});

  final double ratio;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWhole(ratio);

  @override
  void updateRenderObject(BuildContext context, _RenderWhole renderObject) =>
      renderObject.ratio = ratio;
}

class _RenderWhole extends RenderProxySliver {
  _RenderWhole(this._ratio);

  double _ratio;
  set ratio(double value) {
    if (value == _ratio) return;
    _ratio = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    final own = geometry!;
    // Se está recolocando: aún no es la medida buena.
    if (own.scrollOffsetCorrection != null) return;
    final paint = min(
      _whole(own.paintExtent, _ratio),
      constraints.remainingPaintExtent,
    );
    geometry = own.copyWith(
      scrollExtent: _whole(own.scrollExtent, _ratio),
      paintExtent: paint,
      layoutExtent: min(_whole(own.layoutExtent, _ratio), paint),
      maxPaintExtent: max(_whole(own.maxPaintExtent, _ratio), paint),
    );
  }
}

/// El desplazamiento de siempre, redondeado solo para colocar y pintar: el dedo no lo nota.
class _Crisp extends ViewportOffset {
  _Crisp(this._real, this._ratio);

  final ViewportOffset _real;
  final double _ratio;

  @override
  double get pixels => (_real.pixels * _ratio).roundToDouble() / _ratio;

  @override
  bool get hasPixels => _real.hasPixels;

  @override
  bool applyViewportDimension(double viewportDimension) =>
      _real.applyViewportDimension(viewportDimension);

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) =>
      _real.applyContentDimensions(minScrollExtent, maxScrollExtent);

  @override
  void correctBy(double correction) => _real.correctBy(correction);

  @override
  void jumpTo(double pixels) => _real.jumpTo(pixels);

  @override
  Future<void> animateTo(
    double to, {
    required Duration duration,
    required Curve curve,
  }) => _real.animateTo(to, duration: duration, curve: curve);

  @override
  Future<void> moveTo(
    double to, {
    Duration? duration,
    Curve? curve,
    bool? clamp,
  }) => _real.moveTo(to, duration: duration, curve: curve, clamp: clamp);

  @override
  ScrollDirection get userScrollDirection => _real.userScrollDirection;

  @override
  bool get allowImplicitScrolling => _real.allowImplicitScrolling;

  @override
  void addListener(VoidCallback listener) => _real.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _real.removeListener(listener);

  // Se crea otro cada vez que se construye la lista: si es el mismo, no hay que recolocarla.
  @override
  bool operator ==(Object other) =>
      other is _Crisp && other._real == _real && other._ratio == _ratio;

  @override
  int get hashCode => Object.hash(_real, _ratio);
}
