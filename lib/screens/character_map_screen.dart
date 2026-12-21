import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/character_map_provider.dart';
import '../widgets/character_details.dart';
import '../widgets/character_graph.dart';

class CharacterMapScreen extends ConsumerStatefulWidget {
  const CharacterMapScreen({super.key, required this.session});
  final CharacterSession session;
  @override
  ConsumerState<CharacterMapScreen> createState() => _CharacterMapScreenState();
}

class _CharacterMapScreenState extends ConsumerState<CharacterMapScreen> {
  String? selection;
  String? focus;
  String? category;

  Future<void> _confirm(CharacterMapController state) async {
    final estimate = state.estimate.toStringAsFixed(4);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Analizar con Haiku 5.5'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${state.pending.length} bloques · hasta $estimate USD',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              const Text(
                'Se enviará a Claude el texto pendiente hasta el inicio de esta página, con nombres y pasajes anteriores de apoyo. Si has saltado páginas, también se incluirán.',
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
            child: const Text('Analizar'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await state.generate();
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
              LinearProgressIndicator(value: state.completed / state.total),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      state.stopping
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
              if (state.pending.isNotEmpty && !state.offline)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton.icon(
                    onPressed: () => _confirm(state),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: Text(
                      state.map.cursor == 0
                          ? 'Generar mapa'
                          : 'Actualizar mapa',
                    ),
                  ),
                )
              else if (cast.names.isNotEmpty && notice == null)
                Text(
                  'Actualizado · ${state.document!.context.readingPosition}',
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
                          if (cast.names.isNotEmpty) _filters(cast),
                          Expanded(
                            child: cast.names.isEmpty
                                ? _empty(state)
                                : CharacterGraph(
                                    cast: cast,
                                    positions: state.map.positions,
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
