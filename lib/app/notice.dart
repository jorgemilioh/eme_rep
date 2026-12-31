import 'package:material_ui/material_ui.dart';

import '../theme/tones.dart';

/// Aviso breve, por encima de la barra flotante.
void notice(
  BuildContext context,
  String text, {
  double? above,
  (String, VoidCallback)? action,
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: action == null
            ? null
            : SnackBarAction(
                label: action.$1,
                textColor: Tones.text,
                onPressed: action.$2,
              ),
        persist: false,
        margin: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          (above ?? MediaQuery.paddingOf(context).bottom) + 16,
        ),
      ),
    );
}

/// Pregunta antes de algo que no se puede deshacer.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String detail,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Pide un nombre. `null` si se cancela o se deja vacío.
Future<String?> askName(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, action: action, initial: initial),
  );
  return name == null || name.trim().isEmpty ? null : name.trim();
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.action,
    required this.initial,
  });

  final String title;
  final String action;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(hintText: 'Nombre'),
      onSubmitted: (text) => Navigator.pop(context, text),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _name.text),
        child: Text(widget.action),
      ),
    ],
  );
}
