import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, PostgrestException;

import '../models/character_map.dart';
import '../models/claude_reading_context.dart';
import '../services/character_document.dart';
import '../services/character_extraction.dart';
import '../services/character_map_repository.dart';

typedef CharacterSession = ({
  String book,
  Future<ClaudeReadingContext> Function() context,
  RangeResolver resolve,
});

final characterMapProvider = ChangeNotifierProvider.autoDispose
    .family<CharacterMapController, CharacterSession>((ref, session) {
      return CharacterMapController(
        session,
        ref.watch(characterStoreProvider(session.book)),
      )..load();
    });

class CharacterMapController extends ChangeNotifier {
  CharacterMapController(this.session, this.store);
  final CharacterSession session;
  final CharacterStore store;
  CharacterDocument? document;
  CharacterMap map = CharacterMap();
  List<CharacterEntry> entries = [];
  List<List<CharacterPassage>> pending = [];
  bool loading = true;
  bool offline = false;
  bool running = false;
  bool stopping = false;
  bool _closed = false;
  int completed = 0;
  int total = 0;
  String? error;
  String? warning;
  bool get rewound => map.cursor > (document?.text.length ?? 0);
  double get estimate => pending.length * CharacterExtraction.cost(12000, 6144);
  double get spent => map.blocks
      .where((b) => b.end <= (document?.text.length ?? 0))
      .fold<double>(0, (sum, b) => sum + (b.usage['usd'] ?? 0));
  int get rejected => map.blocks
      .where((b) => b.end <= (document?.text.length ?? 0))
      .fold<int>(0, (sum, b) => sum + (b.usage['rejected'] as int? ?? 0));

  void _refresh() {
    if (!_closed) notifyListeners();
  }

  Future<void> _cache() async {
    try {
      await store.cache(map);
    } catch (_) {
      warning = 'El mapa está en la nube. No se pudo guardar una copia local.';
    }
  }

  Future<void> load() async {
    loading = true;
    offline = false;
    error = null;
    warning = null;
    _refresh();
    try {
      final doc = CharacterDocument(await session.context());
      try {
        map = await store.load();
      } catch (_) {
        final copy = await store.cached();
        if (copy == null) rethrow;
        map = copy;
        offline = true;
      }
      entries = map.visible(doc.text);
      pending = doc.pending(map.cursor);
      document = doc;
      if (!offline) await _cache();
    } catch (e) {
      document = null;
      entries = [];
      pending = [];
      error = _message(e);
    } finally {
      loading = false;
      _refresh();
    }
  }

  void stop() {
    stopping = true;
    _refresh();
  }

  Future<void> generate() async {
    final doc = document;
    if (doc == null || running || loading || offline || pending.isEmpty) return;
    running = true;
    stopping = false;
    error = null;
    completed = 0;
    total = pending.length;
    _refresh();
    try {
      final processor = CharacterExtraction(doc, session.resolve);
      while (pending.isNotEmpty && !stopping && !_closed) {
        final pieces = pending.first;
        final request = await doc.request(pieces, entries);
        if (stopping || _closed) break;
        final response = await store.extract(request);
        final block = await processor.validate(pieces, entries, response);
        await store.append(block);
        map.blocks.add(block);
        entries = [...entries, ...block.entries];
        pending.removeAt(0);
        completed++;
        await _cache();
        _refresh();
      }
    } catch (e) {
      error = _message(e);
    } finally {
      running = false;
      _refresh();
    }
  }

  Future<void> move(String id, Offset point) async {
    if (offline || running) return;
    try {
      await store.move(id, point, null);
      map.positions[id] = point;
      await _cache();
    } catch (_) {
      warning = 'No se ha podido sincronizar la posición.';
    }
    _refresh();
  }

  String _message(Object e) {
    if (e is FormatException) return e.message;
    if (e is StateError) return e.message;
    if (e is FunctionException) {
      return switch (e.status) {
        401 => 'Tu sesión ha caducado.',
        429 => 'Límite diario de análisis alcanzado o libro no disponible.',
        413 || 422 =>
          'El fragmento excede la capacidad del modelo. Prueba con un tramo más corto.',
        _ => 'Claude no ha podido analizar este bloque. Puedes reintentarlo.',
      };
    }
    if (e is PostgrestException && e.code == '23505') {
      return 'El mapa ha cambiado en otro dispositivo. Vuelve a cargarlo.';
    }
    return 'No se pudo completar la operación. Comprueba la conexión y vuelve a cargar el mapa.';
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
