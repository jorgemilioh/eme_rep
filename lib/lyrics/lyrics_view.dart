import 'dart:async';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../player/player_model.dart';
import '../src/rust/api/library.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'lyrics_folder.dart';
import 'lyrics_model.dart';

/// La letra, con la línea que suena a la vista. Tocar una línea salta a ella.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.fontSize});

  final double fontSize;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView>
    with SingleTickerProviderStateMixin {
  /// Dónde queda la línea que suena, de arriba abajo.
  static const _focus = .32;

  /// Lo que se espera a volver a seguir la canción tras moverla con el dedo.
  static const _patience = Duration(seconds: 3);

  late final Ticker _ticker = createTicker((_) => _tick());
  final _scroll = ScrollController();
  final _now = ValueNotifier(Duration.zero);
  final _line = ValueNotifier(-1);
  List<GlobalKey> _keys = const [];
  Timer? _reading;

  PlayerModel? _player;
  late LyricsModel _model;
  Lyrics? _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_player != null) return;
    final scope = Scope.of(context);
    _model = scope.lyrics..addListener(_changed);
    _player = scope.player
      ..addListener(_playing)
      ..position.addListener(_moved);
    _changed();
    _playing();
  }

  @override
  void dispose() {
    _model.removeListener(_changed);
    _player
      ?..removeListener(_playing)
      ..position.removeListener(_moved);
    if (_ticker.isActive) unawaited(keepScreenOn(false));
    _ticker.dispose();
    _reading?.cancel();
    _scroll.dispose();
    _now.dispose();
    _line.dispose();
    super.dispose();
  }

  void _changed() {
    if (_model.lyrics != _shown) {
      // Al recogerse se sigue viendo la última, hasta que desaparece.
      if (_model.lyrics == null) return;
      setState(() {
        _shown = _model.lyrics;
        _keys = [for (final _ in _shown!.lines) GlobalKey()];
      });
      _reading?.cancel();
      _reading = null;
      _line.value = -1;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _now.value = _player!.now;
    }
    _tick(jump: true);
  }

  void _playing() {
    // En pausa no se mueve nada: no se gasta batería.
    if (_player!.playing == _ticker.isActive) return;
    _player!.playing ? _ticker.start() : _ticker.stop();
    unawaited(keepScreenOn(_player!.playing));
  }

  void _moved() {
    if (!_ticker.isActive) _tick();
  }

  void _tick({bool jump = false}) {
    final now = _player!.now;
    final back = _now.value - now;
    // El motor informa a saltos: un paso atrás muy corto no es un salto de verdad.
    if (back <= Duration.zero ||
        back >
            const Duration(milliseconds: 300) * max(1, _player!.speed.value)) {
      _now.value = now;
    }
    if (_shown?.synced != true) return;
    final line = _model.lineAt(_now.value);
    if (line == _line.value) return;
    _line.value = line;
    if (_reading == null) _follow(jump: jump);
  }

  void _follow({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final at = _line.value;
      final box = at < 0
          ? null
          : _keys.elementAtOrNull(at)?.currentContext?.findRenderObject();
      final still = jump || Motion.off(context);
      if (box == null) {
        still
            ? _scroll.jumpTo(0)
            : _scroll.animateTo(0, duration: Motion.calm, curve: Motion.curve);
        return;
      }
      _scroll.position.ensureVisible(
        box,
        alignment: _focus,
        duration: still ? Duration.zero : Motion.calm,
        curve: Motion.curve,
      );
    });
  }

  bool _touched(UserScrollNotification _) {
    if (_shown?.synced != true) return false;
    _reading?.cancel();
    _reading = Timer(_patience, () {
      _reading = null;
      _follow();
    });
    return false;
  }

  void _jumpTo(Line line) {
    _reading?.cancel();
    _reading = null;
    final to = Duration(milliseconds: line.startMs) + _model.delay;
    _player!.seek(to < Duration.zero ? Duration.zero : to);
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = _shown;
    if (lyrics == null) return const SizedBox();
    return LayoutBuilder(
      builder: (context, box) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x00000000),
            Color(0xFF000000),
            Color(0xFF000000),
            Color(0x00000000),
          ],
          stops: [0, .1, .85, 1],
        ).createShader(rect),
        child: NotificationListener<UserScrollNotification>(
          onNotification: _touched,
          child: ScrollConfiguration(
            // La barra taparía el final de las líneas.
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: SingleChildScrollView(
              controller: _scroll,
              // Con sitio para que la primera y la última lleguen a su altura.
              padding: lyrics.synced
                  ? EdgeInsets.only(
                      top: box.maxHeight * _focus,
                      bottom: box.maxHeight * (1 - _focus),
                    )
                  : EdgeInsets.symmetric(vertical: box.maxHeight * .1),
              child: ValueListenableBuilder(
                valueListenable: _line,
                builder: (context, at, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, line) in lyrics.lines.indexed)
                      RepaintBoundary(
                        key: _keys[i],
                        child: lyrics.synced
                            ? _SyncedLine(
                                line: line,
                                active: i == at,
                                fontSize: widget.fontSize,
                                now: _now,
                                model: _model,
                                onTap: () => _jumpTo(line),
                              )
                            : Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: Text(
                                  line.text,
                                  style: Texts.row.copyWith(fontSize: 18),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncedLine extends StatelessWidget {
  const _SyncedLine({
    required this.line,
    required this.active,
    required this.fontSize,
    required this.now,
    required this.model,
    required this.onTap,
  });

  final Line line;
  final bool active;
  final double fontSize;
  final ValueNotifier<Duration> now;
  final LyricsModel model;
  final VoidCallback onTap;

  static Color get _waiting => Tones.text.withValues(alpha: .45);

  @override
  Widget build(BuildContext context) {
    final duration = Motion.of(context, Motion.calm);
    return Semantics(
      button: true,
      selected: active,
      child: InkWell(
        borderRadius: round(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: AnimatedScale(
            scale: active ? 1 : .94,
            alignment: Alignment.centerLeft,
            duration: duration,
            curve: Motion.curve,
            child: AnimatedDefaultTextStyle(
              duration: duration,
              style: Texts.title.copyWith(
                fontSize: fontSize,
                height: 1.2,
                letterSpacing: -.3,
                color: active ? Tones.text : _waiting,
              ),
              child: _content(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content() {
    if (line.text.isEmpty) {
      // Un silencio en la letra.
      return Align(
        alignment: Alignment.centerLeft,
        child: Icon(
          Icons.music_note_rounded,
          size: fontSize,
          color: active ? Tones.text : _waiting,
          semanticLabel: 'Sin letra',
        ),
      );
    }
    if (!active || line.words.isEmpty) return Text(line.text);
    return ValueListenableBuilder(
      valueListenable: now,
      builder: (_, now, _) {
        final ms = (now - model.delay).inMilliseconds;
        return Text.rich(
          TextSpan(
            children: [
              for (final word in line.words)
                TextSpan(
                  text: word.text,
                  style: TextStyle(
                    // Cada palabra se enciende al empezar, sin un salto brusco.
                    color: Color.lerp(
                      _waiting,
                      Tones.text,
                      ((ms - word.startMs) / 160).clamp(0, 1),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
