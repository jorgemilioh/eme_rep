import 'package:material_ui/material_ui.dart';

import '../theme/tones.dart';
import 'scope.dart';
import 'shell.dart';

/// Qué secciones se ven en la barra y en qué orden. No forma parte del tema: cambiar de tema
/// no las mueve.
class SectionsOrder extends StatelessWidget {
  const SectionsOrder({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = Scope.of(context).settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final seen = Section.barOf(settings);
        final all = [
          ...seen,
          for (final s in Section.bar)
            if (!seen.contains(s)) s,
        ];
        return ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: all.length,
          onReorderItem: (from, to) {
            final moved = [...all];
            moved.insert(to, moved.removeAt(from));
            Section.keep(settings, [
              for (final s in moved)
                if (seen.contains(s)) s,
            ]);
          },
          itemBuilder: (context, i) {
            final section = all[i];
            final on = seen.contains(section);
            return Padding(
              key: ValueKey(section),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(section.icon, color: on ? Tones.text : Tones.muted),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      section.label,
                      style: Texts.row.copyWith(
                        color: on ? Tones.text : Tones.muted,
                      ),
                    ),
                  ),
                  Semantics(
                    label: section.label,
                    child: Switch(
                      value: on,
                      // Siempre queda al menos una.
                      onChanged: on && seen.length == 1
                          ? null
                          : (_) => Section.keep(settings, [
                              for (final s in all)
                                if (s == section ? !on : seen.contains(s)) s,
                            ]),
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: i,
                    // Las ocultas van siempre al final.
                    enabled: on,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
                      child: Icon(
                        Icons.drag_handle_rounded,
                        color: on ? Tones.muted : Colors.transparent,
                        semanticLabel: 'Arrastrar para ordenar',
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
