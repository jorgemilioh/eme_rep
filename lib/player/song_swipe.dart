import 'package:material_ui/material_ui.dart';

import '../app/scope.dart';
import '../theme/motion.dart';

/// Lo que se desliza a los lados para cambiar de canción.
class SongSwipe extends StatefulWidget {
  const SongSwipe({super.key, required this.width, required this.child});

  /// Lo que mide: basta con llevarlo una cuarta parte.
  final double width;
  final Widget child;

  @override
  State<SongSwipe> createState() => _SongSwipeState();
}

class _SongSwipeState extends State<SongSwipe> {
  double _dx = 0;
  bool _dragging = false;

  void _end(DragEndDetails d) {
    final player = Scope.of(context).player;
    final velocity = d.primaryVelocity ?? 0;
    final far = _dx.abs() > widget.width * .25;
    if (far || velocity.abs() > 500) {
      final left = far ? _dx < 0 : velocity < 0;
      left ? player.next() : player.previous();
    }
    setState(() {
      _dragging = false;
      _dx = 0;
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onHorizontalDragUpdate: (d) => setState(() {
      _dragging = true;
      _dx += d.primaryDelta ?? 0;
    }),
    onHorizontalDragEnd: _end,
    child: AnimatedContainer(
      duration: _dragging ? Duration.zero : Motion.of(context, Motion.calm),
      curve: Motion.curve,
      transform: Matrix4.translationValues(_dx, 0, 0),
      child: widget.child,
    ),
  );
}
