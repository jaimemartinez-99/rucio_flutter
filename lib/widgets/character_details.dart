import 'package:flutter/material.dart';

import '../models/character_map.dart';
import 'character_graph.dart';

class CharacterDetails extends StatelessWidget {
  const CharacterDetails({
    super.key,
    required this.cast,
    required this.id,
    required this.close,
    required this.focus,
    required this.jump,
  });
  final Cast cast;
  final String id;
  final VoidCallback close;
  final VoidCallback focus;
  final ValueChanged<String> jump;

  Future<void> _evidence(BuildContext context, CharacterEntry e) async {
    final warning = cast.relations.review.contains(e)
        ? 'Hay citas que atribuyen vínculos incompatibles a estas personas. Este dato se conserva en la ficha y se oculta en el mapa.\n\n'
        : '';
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Referencia · ${e.reference}'),
        content: SingleChildScrollView(
          child: SelectableText(
            '$warning«${e.quote}»',
            style: const TextStyle(height: 1.55, fontSize: 17),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.menu_book),
            label: const Text('Ir al texto'),
          ),
        ],
      ),
    );
    if (go == true && context.mounted) jump(e.cfi);
  }

  @override
  Widget build(BuildContext context) {
    final items = cast.about(id);
    const groups = {
      Discovery.person: 'Primera aparición registrada',
      Discovery.alias: 'Otros nombres',
      Discovery.physical: 'Descripción física',
      Discovery.personality: 'Personalidad',
      Discovery.relationship: 'Relaciones y cambios',
      Discovery.event: 'Acontecimientos',
    };
    return Material(
      color: const Color(0xff1a1827),
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              title: Text(
                cast.names[id]!,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              trailing: IconButton(
                tooltip: 'Cerrar ficha',
                onPressed: close,
                icon: const Icon(Icons.close),
              ),
            ),
            OutlinedButton.icon(
              onPressed: focus,
              icon: const Icon(Icons.hub_outlined),
              label: const Text('Ver conexiones directas'),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                children: [
                  for (final group in groups.entries)
                    if (items.any((e) => e.kind == group.key)) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 18, bottom: 6),
                        child: Text(
                          group.value,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      for (final entry in items.where(
                        (e) => e.kind == group.key,
                      ))
                        _row(context, entry),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, CharacterEntry e) {
    final needsReview = cast.relations.review.contains(e);
    final relation = e.kind == Discovery.relationship;
    final caption = relation
        ? '${cast.names[e.person]} · ${e.description} → ${cast.names[e.target]}'
        : e.description;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: relation
          ? Icon(Icons.circle, size: 12, color: connections[e.category]?.$2)
          : null,
      title: Text(caption, style: const TextStyle(fontSize: 15, height: 1.4)),
      subtitle: Text(
        '${needsReview ? "Vínculo en duda · " : ""}${e.inferred ? "Interpretación · " : ""}${e.reference} · Ver referencia',
        style: TextStyle(
          color: needsReview
              ? const Color(0xfff2a65a)
              : const Color(0xffb7aecb),
        ),
      ),
      trailing: const Icon(Icons.format_quote_rounded),
      onTap: () => _evidence(context, e),
    );
  }
}

Future<String?> searchCast(
  BuildContext context,
  Cast cast, {
  String initial = '',
}) {
  String query = initial;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final ids =
            cast.names.keys
                .where(
                  (id) => cast
                      .about(id)
                      .any(
                        (e) =>
                            (e.kind == Discovery.person ||
                                e.kind == Discovery.alias) &&
                            e.description.toLowerCase().contains(query),
                      ),
                )
                .toList()
              ..sort((a, b) => cast.names[a]!.compareTo(cast.names[b]!));
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: .75,
            child: Column(
              children: [
                TextFormField(
                  initialValue: initial,
                  autofocus: true,
                  onChanged: (value) =>
                      update(() => query = value.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Nombre o alias',
                  ),
                ),
                if (ids.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Sin coincidencias'),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: ids.length,
                    itemBuilder: (_, index) {
                      final id = ids[index];
                      final aliases = cast
                          .about(id)
                          .where((e) => e.kind == Discovery.alias)
                          .map((e) => e.description)
                          .join(', ');
                      return ListTile(
                        title: Text(cast.names[id]!),
                        subtitle: aliases.isEmpty ? null : Text(aliases),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.pop(ctx, id),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
