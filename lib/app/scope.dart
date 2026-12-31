import 'package:flutter/widgets.dart';

import '../data/data_model.dart';
import '../library/library_model.dart';
import '../lyrics/lyrics_model.dart';
import '../player/player_model.dart';
import '../player/volume_model.dart';
import '../theme/theme_model.dart';
import 'settings.dart';

/// Da acceso a los modelos desde cualquier pantalla.
class Scope extends InheritedWidget {
  const Scope({
    super.key,
    required this.library,
    required this.player,
    required this.settings,
    required this.lyrics,
    required this.volume,
    required this.themes,
    required this.data,
    required super.child,
  });

  final LibraryModel library;
  final PlayerModel player;
  final Settings settings;
  final LyricsModel lyrics;
  final VolumeModel volume;
  final ThemeModel themes;
  final DataModel data;

  static Scope of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Scope>()!;

  @override
  bool updateShouldNotify(Scope oldWidget) => false;
}
