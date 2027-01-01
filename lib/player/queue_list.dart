import 'package:material_ui/material_ui.dart';

import '../app/crisp_scroll.dart';
import '../app/scope.dart';
import '../app/words.dart';
import '../library/track_list.dart';
import '../theme/motion.dart';
import '../theme/tones.dart';
import 'controls.dart';
import 'player_model.dart';

/// La cola sobre lo que haya en pantalla.
Future<void> showQueue(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Tones.surface,
  constraints: const BoxConstraints(maxWidth: 640),
  shape: sheetShape,
  builder: (context) => FractionallySizedBox(
    heightFactor: .85,
    child: Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 20, 12, 8),
          child: _Heading(),
        ),
        Expanded(
          child: QueueList(
            padding: EdgeInsets.fromLTRB(
              12,
              0,
              12,
              MediaQuery.paddingOf(context).bottom + 16,
            ),
          ),
        ),
      ],
    ),
  ),
);

class _Heading extends StatelessWidget {
  const _Heading();

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text('Cola', style: Texts.title.copyWith(fontSize: 24)),
              ),
              ListenableBuilder(
                listenable: player,
                builder: (_, _) =>
                    Text(songs(player.queue.length), style: Texts.detail),
              ),
            ],
          ),
        ),
        const ShuffleButton(),
        const RepeatButton(),
      ],
    );
  }
}

/// Lo que va a sonar: se puede ordenar, quitar y saltar a cualquiera.
class QueueList extends StatefulWidget {
  const QueueList({super.key, required this.padding});

  final EdgeInsets padding;

  @override
  State<QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<QueueList> {
  ScrollController? _scroll;
  late final PlayerModel _player;
  int _at = 0;

  double _offset(int at) =>
      at < 2 ? 0 : (at - 1) * TrackSliver.heightOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scroll != null) return;
    _player = Scope.of(context).player..addListener(_follow);
    _at = _player.queue.at;
    // Se abre con la que suena a la vista.
    _scroll = ScrollController(initialScrollOffset: _offset(_at));
  }

  /// Al cambiar de canción, la lista va detrás.
  void _follow() {
    final at = _player.queue.at;
    if (at == _at) return;
    _at = at;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll!.hasClients) return;
      final to = _offset(at).clamp(0.0, _scroll!.position.maxScrollExtent);
      if (Motion.off(context)) return _scroll!.jumpTo(to);
      _scroll!.animateTo(to, duration: Motion.calm, curve: Motion.curve);
    });
  }

  @override
  void dispose() {
    if (_scroll != null) _player.removeListener(_follow);
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final queue = player.queue;
        return Scrollbar(
          controller: _scroll,
          interactive: true,
          child: CrispScrollView(
            controller: _scroll,
            slivers: [
              SliverPadding(
                padding: widget.padding,
                sliver: SliverReorderableList(
                  itemExtent: TrackSliver.heightOf(context),
                  itemCount: queue.length,
                  onReorderItem: player.move,
                  itemBuilder: (context, i) => TrackRow(
                    key: ObjectKey(queue[i]),
                    track: queue[i].track,
                    current: i == queue.at,
                    onTap: () => player.jump(i),
                    onRemove: () => player.removeAt(i),
                    handle: i,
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

/// Lo que viene después; al tocarlo se abre la cola.
class UpNext extends StatelessWidget {
  const UpNext({super.key});

  @override
  Widget build(BuildContext context) {
    final player = Scope.of(context).player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final next = player.queue.after(ended: true);
        final ink = Shade.of(context, player.current?.color);
        return Tooltip(
          message: 'Cola',
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: ink.text,
              minimumSize: const Size(0, 48),
            ),
            onPressed: () => showQueue(context),
            icon: const Icon(Icons.queue_music_rounded),
            label: Text(
              next == null
                  ? 'Cola'
                  : 'Después: ${player.queue[next].track.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Texts.row.copyWith(color: ink.text),
            ),
          ),
        );
      },
    );
  }
}
