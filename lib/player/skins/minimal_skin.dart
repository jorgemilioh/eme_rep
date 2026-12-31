import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../theme/app_theme.dart';
import '../../theme/tones.dart';
import '../controls.dart';
import '../song_swipe.dart';
import 'player_skin.dart';

/// Solo el título, enorme. La carátula se desvanece al abrirlo.
class MinimalSkin extends PlayerSkin {
  const MinimalSkin();

  @override
  String get id => 'minimo';
  @override
  String get name => 'Mínimo';
  @override
  bool get framed => true;

  @override
  SkinPlan plan(Size size, EdgeInsets safe) {
    final split = SkinPlan.split(size, safe);
    final wide = size.width > size.height;
    final Rect(:left, :right) = wide ? split.art : split.controls;
    return SkinPlan(
      art: Rect.fromLTRB(left, split.art.top, right, split.art.bottom),
      cover: split.art,
      radius: split.radius,
      controls: split.controls,
      lyrics: split.lyrics,
      lyricsSize: split.lyricsSize,
      small: split.small,
      smallRadius: split.smallRadius,
    );
  }

  @override
  Widget cover(Widget child, double open) => open >= 1
      ? const SizedBox()
      : Opacity(opacity: (1 - open * 1.6).clamp(0, 1), child: child);

  @override
  Widget front(SkinPlan plan, double lyrics) => Stack(
    children: [
      Positioned.fromRect(
        rect: plan.art,
        child: Opacity(
          opacity: 1 - lyrics,
          child: IgnorePointer(
            ignoring: lyrics > .5,
            child: SongSwipe(width: plan.art.width, child: const _Title()),
          ),
        ),
      ),
      Positioned.fill(child: StandardControls(plan, heading: false)),
    ],
  );
}

class _Title extends StatelessWidget {
  const _Title();

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final track = player.current;
        if (track == null) return const SizedBox();
        final ground = Tones.stage(track.color);
        final style = Texts.title.copyWith(
          height: 1.02,
          letterSpacing: 0,
          color: Tones.titlesOn(ground),
        );
        return ColoredBox(
          // Para poder deslizar y mantener pulsado también donde no hay letras.
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Align(
                    alignment: Alignment.bottomLeft,
                    child: Text(
                      track.title,
                      textScaler: TextScaler.noScaling,
                      maxLines: _lines,
                      overflow: TextOverflow.ellipsis,
                      style: style.copyWith(
                        fontSize: _fit(context, track.title, style, box),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Texts.row.copyWith(
                        fontSize: 20,
                        color: Tones.mutedOn(ground),
                      ),
                    ),
                  ),
                  if (AppTheme.current.shows(Part.like)) const LikeButton(),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  static const _lines = 5;

  /// El tamaño más grande en el que cabe entero sin partir ninguna palabra.
  static double _fit(
    BuildContext context,
    String title,
    TextStyle style,
    BoxConstraints box,
  ) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final words = title.split(RegExp(r'\s+'));
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: _lines,
    );
    var size = min(96.0, box.maxWidth * .3);
    for (; size > 32; size -= 4) {
      final at = base.copyWith(fontSize: size);
      painter
        ..text = TextSpan(text: title, style: at)
        ..layout(maxWidth: box.maxWidth);
      if (painter.didExceedMaxLines || painter.height > box.maxHeight) continue;
      final whole = words.every((w) {
        painter
          ..text = TextSpan(text: w, style: at)
          ..layout();
        return painter.width <= box.maxWidth;
      });
      if (whole) break;
    }
    painter.dispose();
    return size;
  }
}
