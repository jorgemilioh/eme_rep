import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'tones.dart';

/// Un color a medida: tono, intensidad y luz, o su código. [onChanged] lo enseña en vivo.
Future<Color?> showColorSheet(
  BuildContext context, {
  required String title,
  required Color initial,
  required ValueChanged<Color> onChanged,
}) => showModalBottomSheet<Color>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  // El suyo lo pinta el propio panel, que cambia a la vez que el tema.
  backgroundColor: Colors.transparent,
  elevation: 0,
  // Sin oscurecer lo de detrás: ahí está la vista previa.
  barrierColor: Colors.transparent,
  constraints: const BoxConstraints(maxWidth: 480),
  builder: (_) =>
      _ColorSheet(title: title, initial: initial, onChanged: onChanged),
);

class _ColorSheet extends StatefulWidget {
  const _ColorSheet({
    required this.title,
    required this.initial,
    required this.onChanged,
  });

  final String title;
  final Color initial;
  final ValueChanged<Color> onChanged;

  @override
  State<_ColorSheet> createState() => _ColorSheetState();
}

class _ColorSheetState extends State<_ColorSheet> {
  // Se guarda así, y no como color, para no perder el tono al pasar por el gris.
  late HSLColor _color = HSLColor.fromColor(widget.initial);
  late final _code = TextEditingController(text: AppTheme.hex(widget.initial));

  void _move(HSLColor color) {
    setState(() => _color = color);
    _code.text = AppTheme.hex(color.toColor());
    widget.onChanged(color.toColor());
  }

  void _type(String text) {
    final color = AppTheme.colorOf(text);
    if (color == null) return;
    setState(() => _color = HSLColor.fromColor(color));
    widget.onChanged(color);
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Tones.surface,
    // El borde lo separa del editor, que es del mismo color.
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Tones.muted.withValues(alpha: .4)),
      borderRadius: BorderRadius.vertical(top: Radius.circular(curved(32))),
    ),
    clipBehavior: Clip.antiAlias,
    child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: Texts.row.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            _Band(
              label: 'Tono',
              value: _color.hue / 360,
              colors: [
                for (var h = 0; h <= 360; h += 60)
                  HSLColor.fromAHSL(1, h % 360, .9, .55).toColor(),
              ],
              onChanged: (v) => _move(_color.withHue(v * 360)),
            ),
            _Band(
              label: 'Intensidad',
              value: _color.saturation,
              colors: [
                _color.withSaturation(0).toColor(),
                _color.withSaturation(1).toColor(),
              ],
              onChanged: (v) => _move(_color.withSaturation(v)),
            ),
            _Band(
              label: 'Luz',
              value: _color.lightness,
              colors: [
                for (final l in [0.0, .5, 1.0])
                  _color.withLightness(l).toColor(),
              ],
              onChanged: (v) => _move(_color.withLightness(v)),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _code,
                    onChanged: _type,
                    autocorrect: false,
                    style: Texts.row,
                    decoration: const InputDecoration(labelText: 'Código'),
                  ),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _color.toColor()),
                  child: const Text('Usar color'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Una barra que enseña a qué color lleva cada punto.
class _Band extends StatelessWidget {
  const _Band({
    required this.label,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 8),
      Text(label, style: Texts.detail),
      Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 16,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Tones.muted, width: .5),
              gradient: LinearGradient(colors: colors),
            ),
          ),
          SliderTheme(
            data: const SliderThemeData(padding: EdgeInsets.zero),
            child: Slider(
              value: value.clamp(0, 1),
              activeColor: Colors.transparent,
              inactiveColor: Colors.transparent,
              thumbColor: Tones.text,
              semanticFormatterCallback: (v) =>
                  '$label, ${(v * 100).round()} %',
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    ],
  );
}
