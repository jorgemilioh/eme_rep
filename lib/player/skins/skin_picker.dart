import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/scope.dart';
import '../../library/cover.dart';
import '../../theme/motion.dart';
import '../../theme/tones.dart';
import '../now_playing.dart';
import 'player_skin.dart';

/// Los reproductores de verdad, en pequeño y con lo que suena.
Future<void> showSkinPicker(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        transitionDuration: Motion.of(context, Motion.calm),
        reverseTransitionDuration: Motion.of(context, Motion.quick),
        pageBuilder: (_, _, _) => const SkinPicker(),
        transitionsBuilder: (_, seen, _, page) =>
            FadeTransition(opacity: seen, child: page),
      ),
    );

class SkinPicker extends StatefulWidget {
  const SkinPicker({super.key});

  @override
  State<SkinPicker> createState() => _SkinPickerState();
}

class _SkinPickerState extends State<SkinPicker> {
  late int _at = PlayerSkin.all.indexOf(
    PlayerSkin.of(Scope.of(context).settings),
  );
  PageController? _pages;

  void _go(int to) {
    if (to < 0 || to >= PlayerSkin.all.length) return;
    if (Motion.off(context)) return _pages!.jumpToPage(to);
    _pages!.animateToPage(to, duration: Motion.calm, curve: Motion.curve);
  }

  late bool _pin = PlayerSkin.pinned(Scope.of(context).settings);

  void _choose() {
    unawaited(
      PlayerSkin.all[_at].choose(Scope.of(context).settings, pin: _pin),
    );
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _pages?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(_at - 1),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(_at + 1),
      const SingleActivator(LogicalKeyboardKey.enter): _choose,
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.pop(context),
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 24, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Volver',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'Elige un reproductor',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Texts.title.copyWith(fontSize: 24),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: LayoutBuilder(builder: _carousel)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: const Text('Mantenerlo al cambiar de tema'),
                  value: _pin,
                  onChanged: (pin) => setState(() => _pin = pin),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: FilledButton(
                  onPressed: _choose,
                  child: Text('Usar ${PlayerSkin.all[_at].name}'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _carousel(BuildContext context, BoxConstraints box) {
    final screen = MediaQuery.sizeOf(context);
    // Sin contar el nombre de debajo.
    final height = (box.maxHeight - 48).clamp(40.0, double.infinity);
    final scale = [
      height / screen.height,
      box.maxWidth * .72 / screen.width,
    ].reduce((a, b) => a < b ? a : b);
    final fraction = ((screen.width * scale + 32) / box.maxWidth).clamp(
      .1,
      1.0,
    );
    if (_pages?.viewportFraction != fraction) {
      final old = _pages;
      _pages = PageController(initialPage: _at, viewportFraction: fraction);
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    }
    return PageView.builder(
      key: ValueKey(fraction),
      controller: _pages,
      // Con el ratón también se arrastra.
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      itemCount: PlayerSkin.all.length,
      onPageChanged: (i) => setState(() => _at = i),
      itemBuilder: (context, i) {
        final skin = PlayerSkin.all[i];
        final chosen = i == _at;
        return Semantics(
          button: true,
          selected: chosen,
          label: skin.name,
          excludeSemantics: true,
          onTap: chosen ? _choose : () => _go(i),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: chosen ? _choose : () => _go(i),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox.fromSize(
                  size: screen * scale,
                  child: ClipRRect(
                    borderRadius: round(28),
                    child: FittedBox(
                      child: SizedBox.fromSize(
                        size: screen,
                        child: IgnorePointer(child: SkinPreview(skin)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  skin.name,
                  style: Texts.row.copyWith(
                    color: chosen ? Tones.text : Tones.muted,
                    fontWeight: chosen ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Un reproductor abierto del todo, sin gestos.
class SkinPreview extends StatelessWidget {
  const SkinPreview(this.skin, {super.key});

  final PlayerSkin skin;

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    final size = MediaQuery.sizeOf(context);
    final plan = skin.plan(size, MediaQuery.viewPaddingOf(context));
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final track = player.current;
        if (track == null) return const SizedBox();
        return Material(
          color: Tones.stage(track.color),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Backdrop(track),
                ?skin.behind(plan, 0),
                Positioned.fromRect(
                  rect: plan.cover,
                  child: skin.cover(
                    Cover(
                      track.cover,
                      radius: plan.radius,
                      border: skin.framed ? 0 : null,
                      decoded: plan.cover.longestSide,
                    ),
                    1,
                  ),
                ),
                skin.front(plan, 0),
              ],
            ),
          ),
        );
      },
    );
  }
}
