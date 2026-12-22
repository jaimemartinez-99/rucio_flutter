import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/character_map_provider.dart';
import '../models/character_map.dart';
import '../services/character_relationships.dart';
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

  bool creating = false;
  String? draftName;

  Future<void> _scope(CharacterMapController state, bool complete) async {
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

  Widget _setup(CharacterMapController state) {
    final paid = state.pending.isNotEmpty;
    final estimate = state.estimate.toStringAsFixed(4);
    final hasVersions = state.map.versions.isNotEmpty;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: ValueKey(state.whole),
                initialValue: draftName ?? state.suggestedTitle,
                maxLength: 120,
                onChanged: (value) => draftName = value,
                decoration: const InputDecoration(
                  labelText: 'Nombre del mapa',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final complete in [false, true])
                    ChoiceChip(
                      selected: state.whole == complete,
                      showCheckmark: false,
                      label: Text(
                        complete ? 'Libro completo · 100 %' : 'Hasta mi página',
                      ),
                      onSelected: (_) {
                        if (complete != state.whole) _scope(state, complete);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (state.canCreate) ...[
                Text(
                  'Coste estimado · $estimate USD',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  !paid
                      ? 'El análisis ya está guardado.'
                      : 'Haiku 5.5 · ${state.pending.length} bloques. Estimación con el máximo de tokens por bloque. El coste real depende de la respuesta y de los reintentos.',
                ),
                const SizedBox(height: 10),
                if (paid)
                  Text(
                    state.whole
                        ? 'Se enviará a Claude el texto pendiente hasta el final del libro, incluido el desenlace.'
                        : 'Se enviará a Claude el texto pendiente hasta el inicio de esta página, incluidas las páginas saltadas.',
                  ),
                if (state.map.cursor > 0 && paid)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '${state.map.blocks.length} bloques guardados · ${state.pending.length} pendientes. Se continuará desde el bloque ${state.map.blocks.length + 1}.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
              ] else
                Text(
                  state.limit == 0
                      ? 'Todavía no hay texto antes de esta página.'
                      : state.rewound
                      ? 'Hay un análisis posterior a tu página actual.'
                      : 'Ya tienes un mapa para esta posición.',
                ),
              if (state.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    state.error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: !state.canCreate
                    ? null
                    : () async {
                        FocusScope.of(context).unfocus();
                        _reset();
                        creating = false;
                        await state.generate(draftName);
                        if (mounted &&
                            state.error == null &&
                            state.selected != null) {
                          draftName = null;
                        }
                      },
                icon: const Icon(Icons.hub_outlined),
                label: Text(
                  paid && state.resuming
                      ? 'Reanudar mapa'
                      : paid || !state.canCreate
                      ? 'Generar mapa'
                      : 'Guardar mapa',
                ),
              ),
              TextButton(
                onPressed: () {
                  if (hasVersions) {
                    setState(() => creating = false);
                  } else {
                    Navigator.pop(context);
                  }
                },
                child: const Text('Cancelar'),
              ),
            ],
          ),
        ),
      ),
    );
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

  Future<void> _review(Cast cast) async {
    final pairs = {
      for (final e in cast.relations.review) CharacterRelationships.pair(e): e,
    };
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Vínculos con citas contradictorias'),
        children: [
          for (final e in pairs.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, e.person),
              child: Text('${cast.names[e.person]} y ${cast.names[e.target]}'),
            ),
        ],
      ),
    );
    if (mounted && id != null) _open(cast, id);
  }

  Widget _status(CharacterMapController state, Cast cast) {
    final remaining = state.remaining;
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
              if (state.splits > 0)
                const Text(
                  'Se ha dividido un bloque para comprobar fragmentos más cortos.',
                ),
              LinearProgressIndicator(
                value: state.total == 0 ? null : state.completed / state.total,
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.completed == state.total
                              ? 'Guardando mapa…'
                              : state.stopping
                              ? 'Terminando bloque…'
                              : 'Bloque ${state.completed + 1} de ${state.total}',
                        ),
                        if (remaining != null)
                          Text(
                            remaining.inSeconds >= 90
                                ? 'Quedan unos ${(remaining.inSeconds / 60).round()} min'
                                : 'Tiempo restante ≈ ${remaining.inSeconds.clamp(1, 90)} s',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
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
              if (cast.relations.disputed.isNotEmpty)
                TextButton.icon(
                  onPressed: () => _review(cast),
                  icon: const Icon(Icons.warning_amber_rounded, size: 18),
                  label: Text(
                    'Revisar vínculos en duda (${cast.relations.disputed.length})',
                  ),
                ),
              if (state.unverified > 0)
                Text(
                  'Bloques sin citas verificables: ${state.unverified}. Se excluyeron sus datos.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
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
                    onPressed: () => setState(() => creating = true),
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
    final setup =
        !state.running &&
        !state.offline &&
        (creating || state.map.versions.isEmpty);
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
            if (cast.names.isNotEmpty && !setup)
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
                      state.load(wholeBook: state.whole);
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
              : setup
              ? _setup(state)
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
