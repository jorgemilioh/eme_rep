import 'package:flutter/widgets.dart';

import 'app_theme.dart';

/// Ritmo de la app, según el tema. Si el sistema pide menos movimiento, no hay ninguno.
abstract final class Motion {
  static Duration get quick => _at(180);
  static Duration get calm => _at(350);
  static const curve = Curves.easeOutCubic;

  static Duration _at(int ms) =>
      Duration(milliseconds: (ms / AppTheme.current.speed).round());

  static bool get bounces => AppTheme.current.bounce > 0;

  /// Lo que se mueve con el dedo: sigue la velocidad con que se suelta.
  static SpringDescription get spring {
    final AppTheme(:speed, :bounce) = AppTheme.current;
    return SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: 420 * speed * speed,
      ratio: 1 - bounce * .55,
    );
  }

  static bool off(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration of(BuildContext context, Duration duration) =>
      off(context) ? Duration.zero : duration;
}
