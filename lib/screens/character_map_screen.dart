import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/character_map_provider.dart';
import '../models/character_map.dart';
import '../widgets/character_details.dart';
import '../widgets/character_graph.dart';

class CharacterMapScreen extends ConsumerStatefulWidget {
  const CharacterMapScreen({super.key, required this.session, this.lookup});
  final String? lookup;
  final CharacterSession session;
  @override
  ConsumerState<CharacterMapScreen> createState() => _CharacterMapScreenState();
}

class _CharacterMapScreenState extends ConsumerState<CharacterMapScreen> {
  String? selection;
  String? focus;
  String? category;
  bool lookedUp = false;

  void _reset() {
    setState(() {
      selection = null;
      focus = null;
      category = null;
    });
  }

  Future<void> _scope(CharacterMapController state, bool complete) async {
    if (complete) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Libro completo · 100 %'),
          content: const Text(
            'Incluye el desenlace aunque hayas vuelto a una página anterior. Tu posición de lectura se conservará. Ver los mapas guardados es gratis.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Ya lo he terminado'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    _reset();
    await state.load(wholeBook: complete);
  }

  Future<void> _versions(CharacterMapController state) async {
    final end = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text('Mapas guardados'),
            subtitle: Text('Abrir un mapa no consume IA.'),
          ),
          for (final v in state.map.versions.reversed)
            ListTile(
              selected: state.selected == v,
              leading: Icon(
                v.end > state.limit
                    ? Icons.visibility_off_outlined
                    : Icons.hub_outlined,
              ),
              title: Text(v.title),
              subtitle: Text(
                [
                  if (v.whole) '100 %',
                  MaterialLocalizations.of(ctx).formatShortDate(v.created),
                  TimeOfDay.fromDateTime(v.created).format(ctx),
                  if (v.end > state.limit) 'Contiene información posterior',
                ].join(' · '),
              ),
              onTap: () => Navigator.pop(ctx, v.end),
            ),
        ],
      ),
    );
    if (end == null || !mounted) return;
    final later = end > state.limit;
    if (later) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Mapa posterior a tu página'),
          content: const Text(
            'Este mapa guardado puede revelar acontecimientos que aún no has leído.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Abrir mapa'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    final found = state.map.versions.where((v) => v.end == end).firstOrNull;
    if (found != null) {
      _reset();
      state.openVersion(found, confirmedLater: later);
      if (widget.lookup != null) await _lookup(Cast(state.entries));
    }
  }

  Widget _versionsBar(CharacterMapController state) => Material(
    color: const Color(0xff1a1827),
    child: Column(
      children: [
        if (state.map.versions.isNotEmpty)
          ListTile(
            dense: true,
            enabled: !state.running,
            onTap: () => _versions(state),
            leading: const Icon(Icons.collections_bookmark_outlined),
            title: Text(
              state.selected?.title ?? 'Mapas guardados',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              'Ver mapas del libro (${state.map.versions.length})${state.selected?.whole == true ? " · 100 %" : ""}',
            ),
            trailing: const Icon(Icons.expand_more),
          ),
        if (!state.running)
          TextButton.icon(
            icon: Icon(state.whole ? Icons.bookmark_outline : Icons.menu_book),
            onPressed: () => _scope(state, !state.whole),
            label: Text(
              state.whole
                  ? 'Volver al límite de mi página'
                  : 'Libro completo · 100 %',
            ),
          ),
      ],
    ),
  );

  Future<void> _lookup(Cast cast) async {
    final query = widget.lookup!.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-záéíóúüñ0-9 ]'),
      '',
    );
    final names = cast.entries.where(
      (e) => e.kind == Discovery.person || e.kind == Discovery.alias,
    );
    final exact = names.where((e) => e.description.toLowerCase() == query);
    final hits =
        (exact.isNotEmpty
                ? exact
                : names.where(
                    (e) => e.description.toLowerCase().contains(query),
                  ))
            .map((e) => e.person)
            .toSet();
    if (hits.length == 1) {
      _open(cast, hits.single);
      return;
    }
    if (cast.names.isNotEmpty) {
      final id = await searchCast(context, cast, initial: query);
      if (mounted && id != null) _open(cast, id);
    }
  }

  Future<void> _confirm(CharacterMapController state) async {
    final estimate = state.estimate.toStringAsFixed(4);
    var title = state.suggestedTitle;
    final paid = state.pending.isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(paid ? 'Analizar con Haiku 5.5' : 'Guardar mapa'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                initialValue: title,
                maxLength: 120,
                onChanged: (value) => title = value,
                decoration: const InputDecoration(labelText: 'Nombre del mapa'),
              ),
              Text(
                '${state.pending.length} bloques · hasta $estimate USD',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              Text(
                !paid
                    ? 'Se reutilizará el análisis guardado.'
                    : state.whole
                    ? 'Libro completo · 100 %. Se enviará a Claude el texto pendiente hasta el final, con nombres y pasajes de apoyo.'
                    : 'Se enviará a Claude el texto pendiente hasta el inicio de esta página, con nombres y pasajes anteriores de apoyo. Si has saltado páginas, también se incluirán.',
              ),
              const SizedBox(height: 12),
              const Text(
                'Rucio guardará en tu cuenta los datos y las citas breves. Puedes detener el análisis al terminar cada bloque. La IA puede equivocarse.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(paid ? 'Analizar' : 'Guardar'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _reset();
      await state.generate(title);
    }
  }

  void _open(Cast cast, String id) {
    final wide = MediaQuery.sizeOf(context).width >= 850;
    if (wide) setState(() => selection = id);
    void close() {
      if (wide) {
        setState(() => selection = null);
      } else {
        Navigator.pop(context);
      }
    }

    if (!wide) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => FractionallySizedBox(
          heightFactor: .82,
          child: _details(cast, id, close),
        ),
      );
    }
  }

  Widget _details(Cast cast, String id, VoidCallback close) => CharacterDetails(
    cast: cast,
    id: id,
    close: close,
    focus: () {
      close();
      setState(() {
        focus = id;
        category = null;
      });
    },
    jump: (cfi) {
      close();
      Navigator.pop(context, cfi);
    },
  );

  Widget _filters(Cast cast) => SizedBox(
    height: 54,
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      scrollDirection: Axis.horizontal,
      children: [
        if (focus != null)
          Center(
            child: InputChip(
              label: Text(cast.names[focus] ?? ''),
              onDeleted: () => setState(() => focus = null),
            ),
          ),
        for (final type in <String?>[null, ...connections.keys])
          if (type == null || cast.latest.values.any((e) => e.category == type))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Center(
                child: ChoiceChip(
                  showCheckmark: false,
                  selected: category == type,
                  selectedColor: const Color(0xff463527),
                  avatar: type == null
                      ? null
                      : Icon(
                          Icons.circle,
                          size: 12,
                          color: connections[type]?.$2,
                        ),
                  label: Text(connections[type]?.$1 ?? 'Todos'),
                  onSelected: (_) => setState(() => category = type),
                ),
              ),
            ),
      ],
    ),
  );

  Widget _empty(CharacterMapController state) {
    final empty = state.document?.text.isEmpty ?? true;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.hub_outlined,
                size: 64,
                color: Color(0xfff2a65a),
              ),
              const SizedBox(height: 18),
              Text(
                state.running ? 'Buscando personajes…' : '¿Quién es quién?',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 10),
              Text(
                state.rewound
                    ? 'Aún no hay bloques completos antes de esta página.'
                    : empty
                    ? 'Avanza una página para empezar a descubrir personajes.'
                    : state.pending.isEmpty
                    ? 'No se encontraron personajes con citas verificables.'
                    : state.whole
                    ? 'Analiza toda la obra, incluida la última página.'
                    : 'Descubre personajes, vínculos y acontecimientos con referencias al libro. El mapa llega hasta el inicio de la página actual.',
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.55),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _status(CharacterMapController state, Cast cast) {
    final notice =
        state.error ??
        state.warning ??
        (state.offline
            ? 'Copia local · Solo lectura'
            : state.visibleEnd > state.limit
            ? 'Mapa posterior a la página actual'
            : state.rewound
            ? 'Solo se muestran los bloques completos anteriores a esta página.'
            : null);
    return Material(
      color: const Color(0xff1a1827),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (notice != null)
              Text(
                notice,
                style: TextStyle(
                  color: state.error != null
                      ? Theme.of(context).colorScheme.error
                      : const Color(0xfff2a65a),
                ),
              ),
            if (state.running) ...[
              LinearProgressIndicator(
                value: state.total == 0 ? null : state.completed / state.total,
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      state.total == 0
                          ? 'Guardando mapa…'
                          : state.stopping
                          ? 'Terminando bloque…'
                          : 'Bloque ${(state.completed + 1).clamp(1, state.total)} de ${state.total}',
                    ),
                  ),
                  TextButton(
                    onPressed: state.stopping ? null : state.stop,
                    child: const Text('Detener'),
                  ),
                ],
              ),
            ] else ...[
              if (cast.names.isNotEmpty)
                Text(
                  '${cast.names.length} personajes · ${cast.latest.length} vínculos · ${state.spent.toStringAsFixed(4)} USD',
                  textAlign: TextAlign.center,
                ),
              if (state.rejected > 0)
                Text(
                  'Datos descartados sin verificar: ${state.rejected}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (state.canCreate)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton.icon(
                    onPressed: () => _confirm(state),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: Text(
                      state.map.cursor == 0
                          ? 'Generar mapa'
                          : 'Crear nuevo mapa',
                    ),
                  ),
                )
              else if (cast.names.isNotEmpty && notice == null)
                Text(
                  state.selected?.whole == true
                      ? 'Libro completo · 100 %'
                      : state.selected == null
                      ? state.document!.context.readingPosition
                      : 'Mapa guardado',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(characterMapProvider(widget.session));
    final cast = Cast(state.entries);
    if (!state.loading &&
        state.document != null &&
        widget.lookup != null &&
        !lookedUp) {
      lookedUp = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _lookup(cast);
      });
    }
    final wide = MediaQuery.sizeOf(context).width >= 850;
    return PopScope(
      canPop: !state.running,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && state.running) state.stop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Cerrar mapa',
            onPressed: state.running ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
          title: const Text(
            'Mapa de personajes',
            style: TextStyle(fontSize: 18),
          ),
          actions: [
            if (cast.names.isNotEmpty)
              IconButton(
                tooltip: 'Buscar personaje',
                onPressed: state.running
                    ? null
                    : () async {
                        final id = await searchCast(context, cast);
                        if (mounted && id != null) _open(cast, id);
                      },
                icon: const Icon(Icons.search),
              ),
            IconButton(
              tooltip: 'Volver a cargar',
              onPressed: state.loading || state.running
                  ? null
                  : () {
                      setState(() {
                        focus = null;
                        category = null;
                        selection = null;
                      });
                      state.load();
                    },
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: state.loading
              ? const Center(child: CircularProgressIndicator())
              : state.document == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          state.error ?? 'El mapa no está disponible.',
                          textAlign: TextAlign.center,
                        ),
                        TextButton(
                          onPressed: state.load,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          _versionsBar(state),
                          if (cast.names.isNotEmpty) _filters(cast),
                          Expanded(
                            child: cast.names.isEmpty
                                ? _empty(state)
                                : CharacterGraph(
                                    cast: cast,
                                    key: ValueKey(state.selected?.end),
                                    positions:
                                        state.selected?.positions ??
                                        state.map.positions,
                                    focus: focus,
                                    category: category,
                                    onMove: state.running || state.offline
                                        ? null
                                        : state.move,
                                    open: (id) {
                                      if (!state.running) _open(cast, id);
                                    },
                                  ),
                          ),
                          _status(state, cast),
                        ],
                      ),
                    ),
                    if (wide &&
                        selection != null &&
                        !state.running &&
                        cast.names.containsKey(selection))
                      SizedBox(
                        width: 360,
                        child: _details(
                          cast,
                          selection!,
                          () => setState(() => selection = null),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
