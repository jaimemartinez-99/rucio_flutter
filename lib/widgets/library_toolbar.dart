import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/book.dart';
import '../providers/books_provider.dart';
import '../providers/library_provider.dart';

class LibrarySettingsDrawer extends ConsumerWidget {
  const LibrarySettingsDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(libraryOptionsProvider);
    final controller = ref.read(libraryOptionsProvider.notifier);
    final width = MediaQuery.sizeOf(context).width;
    final columns = options.gridColumns(width);
    final maxColumns = LibraryOptions.maxColumns(width);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Drawer(
      width: 360,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Biblioteca', style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Cerrar ajustes',
                  icon: const Icon(Icons.close),
                  onPressed: () => Scaffold.of(context).closeEndDrawer(),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Vista', style: theme.textTheme.titleSmall),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.grid_view_rounded),
                  label: Text('Portadas'),
                  tooltip: 'Vista clásica',
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.shelves),
                  label: Text('Estantes'),
                  tooltip: 'Vista de estantes',
                ),
              ],
              selected: {options.shelves},
              onSelectionChanged: (value) =>
                  controller.update(shelves: value.single),
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: colors.primary.withValues(alpha: .16),
                selectedForegroundColor: colors.primary,
                side: BorderSide(
                  color: colors.onSurface.withValues(alpha: .17),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
            ),
            if (!options.shelves) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Libros por fila · $columns',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  TextButton(
                    onPressed: options.columns == 0
                        ? null
                        : () => controller.update(columns: 0),
                    child: const Text('Auto'),
                  ),
                ],
              ),
              Slider(
                value: columns.toDouble(),
                min: 1,
                max: maxColumns.toDouble(),
                divisions: maxColumns > 1 ? maxColumns - 1 : null,
                label: '$columns',
                onChanged: (value) => controller.update(columns: value.round()),
              ),
            ] else
              const _PageStatus(),
            const Divider(height: 36),
            Text('Ordenar por', style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final sort in LibrarySort.values)
                  ChoiceChip(
                    label: Text(sort.label),
                    selected: sort == options.sort,
                    checkmarkColor: colors.primary,
                    labelStyle: TextStyle(
                      color: sort == options.sort
                          ? colors.primary
                          : colors.onSurface,
                    ),
                    selectedColor: colors.primary.withValues(alpha: .16),
                    onSelected: (_) => controller.update(sort: sort),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(options.ascending ? 'Ascendente' : 'Descendente'),
              leading: Icon(
                options.ascending ? Icons.arrow_upward : Icons.arrow_downward,
                color: colors.primary,
              ),
              trailing: const Icon(Icons.swap_vert),
              onTap: () => controller.update(ascending: !options.ascending),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageStatus extends ConsumerWidget {
  const _PageStatus();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pages = ref.watch(shelfPagesProvider);
    final books = ref.watch(booksProvider.select((state) => state.books));
    final missing = books
        .where((b) => b.filePath != null && !pages.counts.containsKey(b.id))
        .toList();
    if (pages.busy) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        title: Text(
          pages.downloading
              ? 'Descargando EPUB · Faltan ${missing.length}'
              : 'Leyendo páginas',
        ),
      );
    }
    if (missing.isEmpty) return const SizedBox.shrink();
    return TextButton.icon(
      onPressed: () => _download(context, ref, missing),
      icon: const Icon(Icons.cloud_download_outlined),
      label: const Text('Calcular tamaños pendientes'),
    );
  }

  Future<void> _download(
    BuildContext context,
    WidgetRef ref,
    List<Book> books,
  ) async {
    final bytes = books.fold<int>(0, (total, b) => total + (b.fileSize ?? 0));
    final size = books.every((b) => b.fileSize != null)
        ? ' (${(bytes / 1048576).toStringAsFixed(1)} MB)'
        : '';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Calcular tamaños pendientes'),
        content: Text(
          'Se descargarán ${books.length} EPUB$size en este dispositivo. Si falta la paginación, se estimará según el texto. Mientras tanto, los libros sin datos tendrán un grosor medio.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Descargar'),
          ),
        ],
      ),
    );
    if (!context.mounted || confirm != true) return;
    await ref.read(shelfPagesProvider.notifier).downloadMissing();
    if (!context.mounted) return;
    final counts = ref.read(shelfPagesProvider).counts;
    if (books.any((b) => !counts.containsKey(b.id))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Quedan libros sin calcular. Puedes volver a intentarlo.',
          ),
        ),
      );
    }
  }
}
