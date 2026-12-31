import 'package:material_ui/material_ui.dart';

import '../app/notice.dart';
import '../app/scope.dart';
import '../app/settings_page.dart';
import '../app/words.dart';
import '../src/rust/api/library.dart';
import '../theme/tones.dart';
import 'sections.dart';

/// Deja de enseñar una carpeta y sus subcarpetas, también en la cola. Sus archivos no se tocan.
/// `false` si se cancela.
Future<bool> hideFolder(BuildContext context, Folder folder) async {
  final Scope(:library, :player, :data) = Scope.of(context);
  final name = splitPath(folder.path).$1;
  // La página de la carpeta se cierra después.
  final screen = Navigator.of(context, rootNavigator: true).context;
  final all = await library.library.folders();
  final within = all
      .where((f) => f.path != folder.path && f.path.startsWith(folder.path))
      .length;
  if (!context.mounted) return false;
  if (within > 0 &&
      !await confirm(
        context,
        title: '¿Ocultar «$name»?',
        detail:
            'Dentro hay ${folders(within)} más con música, y se '
            '${within == 1 ? 'oculta' : 'ocultan'} también. Tus archivos no '
            'se tocan.',
        action: 'Ocultar',
      )) {
    return false;
  }
  final gone = await library.hideFolder(folder.path);
  await player.drop(gone);
  await data.load();
  if (screen.mounted) {
    notice(
      screen,
      'Oculta «$name»: ${songs(gone.length)}',
      action: ('Deshacer', () => library.showFolder(folder.path)),
    );
  }
  return true;
}

Future<void> showHidden(BuildContext context) =>
    showOver<void>(context, const HiddenPage());

/// Las carpetas ocultas, para volver a enseñarlas.
class HiddenPage extends StatelessWidget {
  const HiddenPage({super.key});

  @override
  Widget build(BuildContext context) {
    final model = Scope.of(context).library;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => OverPage(
        title: 'Carpetas ocultas',
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Text(
              model.hidden.isEmpty
                  ? 'No hay ninguna. Para ocultar una, abre su menú en la '
                        'sección Carpetas.'
                  : 'Lo que tienen dentro no aparece ni suena. Los archivos '
                        'siguen en su sitio.',
              style: Texts.row.copyWith(color: Tones.muted),
            ),
          ),
          for (final path in model.hidden)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(splitPath(path).$1, style: Texts.row),
                        Text(splitPath(path).$2, style: Texts.detail),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  QuietButton('Mostrar', () => model.showFolder(path)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
