import 'package:material_ui/material_ui.dart';

import 'player_skin.dart';

/// La carátula grande sobre su propio desenfoque.
class CoverSkin extends PlayerSkin {
  const CoverSkin();

  @override
  String get id => 'caratula';
  @override
  String get name => 'Carátula';
  @override
  bool get coverRests => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) => SkinPlan.split(size, safe);

  @override
  Widget front(SkinPlan plan, double lyrics) => StandardControls(plan);
}
