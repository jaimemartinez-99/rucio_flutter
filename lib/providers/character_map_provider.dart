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
import '../services/claude_retrieval_service.dart';

typedef CharacterSession = ({
  String book,
  bool completedBook,
  Future<ClaudeReadingContext> Function(bool) context,
  RangeResolver Function(String) resolver,
});

final characterMapProvider = ChangeNotifierProvider.autoDispose
    .family<CharacterMapController, CharacterSession>((ref, session) {
      return CharacterMapController(
        session,
        ref.watch(characterStoreProvider(session.book)),
      )..load(preferWhole: session.completedBook);
    });

class CharacterMapController extends ChangeNotifier {
  CharacterMapController(this.session, this.store);
  final CharacterSession session;
  final CharacterStore store;
  CharacterDocument? document;
  CharacterMap map = CharacterMap();
  List<CharacterEntry> entries = [];
  List<List<CharacterPassage>> pending = [];
  CharacterVersion? selected;
  bool whole = false;
  bool loading = true;
  int get limit => document?.text.length ?? 0;
  bool get canCreate =>
      limit > 0 &&
      !offline &&
      !rewound &&
      !map.versions.any((v) => v.end == limit);
  int get visibleEnd => selected?.end ?? limit;
  String get suggestedTitle {
    final ctx = document!.context;
    final chapter =
        ctx.chapterNumber ??
        ctx.sections.reversed
            .map((s) => readingChapterAt(s.text, s.text.length))
            .whereType<int>()
            .firstOrNull;
    if (chapter != null) return 'Mapa hasta capítulo $chapter';
    if (whole) return 'Mapa del libro completo';
    if (ctx.percentage != null) {
      return 'Mapa hasta el ${ctx.percentage!.toStringAsFixed(1)} %';
    }
    return 'Mapa hasta sección ${ctx.sections.length}';
  }

  void openVersion(CharacterVersion version, {bool confirmedLater = false}) {
    if (running ||
        loading ||
        !map.versions.contains(version) ||
        (version.end > limit && !confirmedLater)) {
      return;
    }
    selected = version;
    entries = map.blocks
        .where((b) => b.end <= version.end)
        .expand((b) => b.entries)
        .toList();
    _refresh();
  }

  bool offline = false;
  bool running = false;
  bool stopping = false;
  bool _closed = false;
  int completed = 0;
  int total = 0;
  final _blockTimes = <int>[];
  Duration? get remaining {
    if (!running || stopping || pending.isEmpty || _blockTimes.isEmpty) {
      return null;
    }
    final sum = _blockTimes.fold<int>(0, (n, t) => n + t);
    return Duration(milliseconds: sum * pending.length ~/ _blockTimes.length);
  }

  String? error;
  String? warning;
  bool get rewound => map.cursor > (document?.text.length ?? 0);
  double get estimate => pending.length * CharacterExtraction.cost(12000, 8192);
  double retryCost = 0;
  int splits = 0;
  bool get resuming =>
      map.cursor > (map.versions.lastOrNull?.end ?? 0) && !rewound;
  int get unverified => map.blocks
      .where((b) => b.end <= visibleEnd && b.usage['unverified'] == true)
      .length;
  double get spent => map.blocks
      .where((b) => b.end <= visibleEnd)
      .fold<double>(0, (sum, b) => sum + (b.usage['usd'] ?? 0));
  int get rejected => map.blocks
      .where((b) => b.end <= visibleEnd)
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

  Future<void> load({bool wholeBook = false, bool preferWhole = false}) async {
    whole = wholeBook;
    selected = null;
    loading = true;
    offline = false;
    error = null;
    warning = null;
    _refresh();
    try {
      try {
        map = await store.load();
      } catch (_) {
        final copy = await store.cached();
        if (copy == null) rethrow;
        map = copy;
        offline = true;
      }
      if (preferWhole && map.versions.isEmpty) whole = true;
      final doc = CharacterDocument(await session.context(whole));
      entries = map.visible(doc.text);
      pending = doc.pending(map.cursor);
      document = doc;
      final latest = map.versions.where((v) => v.end <= limit).lastOrNull;
      if (latest != null) {
        selected = latest;
        entries = map.blocks
            .where((b) => b.end <= latest.end)
            .expand((b) => b.entries)
            .toList();
      }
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

  bool _splitFirst() {
    final smaller = CharacterDocument.split(pending.first);
    if (smaller.isEmpty) return false;
    pending.replaceRange(0, 1, smaller);
    splits++;
    total++;
    _refresh();
    return true;
  }

  Future<void> generate([String? name]) async {
    final doc = document;
    if (doc == null || running || loading || !canCreate) return;
    final source = map.versions.lastOrNull?.positions ?? map.positions;
    selected = null;
    entries = map.visible(doc.text);
    running = true;
    stopping = false;
    error = null;
    completed = map.blocks.length;
    total = completed + pending.length;
    _blockTimes.clear();
    final elapsed = Stopwatch()..start();
    var retryEnd = 0;
    splits = 0;
    _refresh();
    try {
      final processor = CharacterExtraction(
        doc,
        session.resolver(doc.context.cutoffCfi),
      );
      while (pending.isNotEmpty && !stopping && !_closed) {
        final pieces = pending.first;
        final phase = Stopwatch()..start();
        final request = await doc.request(pieces, entries);
        if (stopping || _closed) break;
        final prepared = phase.elapsedMilliseconds;
        final Json response;
        try {
          if (pending.length > 1) doc.prepare(pending[1]);
          response = await store.extract(request);
        } on FunctionException catch (e) {
          final details = e.details;
          final truncated =
              e.status == 422 &&
              details is Map &&
              details['error'] == 'max_tokens';
          if (!truncated && e.status != 413) rethrow;
          if (truncated) {
            final fee = CharacterExtraction.cost(
              details['input'] as int,
              details['output'] as int,
            );
            retryCost += fee;
          }
          if (!_splitFirst()) rethrow;
          continue;
        }
        final received = phase.elapsedMilliseconds;
        CharacterBlock block;
        try {
          block = await processor.validate(pieces, entries, response);
        } on UnverifiedEvidence catch (e) {
          if (pieces.first.start >= retryEnd && _splitFirst()) {
            retryEnd = pieces.last.end;
            retryCost += e.block.usage['usd'] as double;
            continue;
          }
          block = e.block;
        }
        block.usage.addAll({
          'prepare_ms': prepared,
          'request_ms': received - prepared,
          'validate_ms': phase.elapsedMilliseconds - received,
        });
        if (retryCost > 0) {
          block.usage['retry_usd'] = retryCost;
          block.usage['usd'] += retryCost;
        }
        await store.append(block);
        retryCost = 0;
        map.blocks.add(block);
        entries = [...entries, ...block.entries];
        pending.removeAt(0);
        completed++;
        await _cache();
        _blockTimes.add(elapsed.elapsedMilliseconds);
        if (_blockTimes.length > 5) _blockTimes.removeAt(0);
        elapsed.reset();
        _refresh();
      }
      if (pending.isEmpty && !_closed) {
        final version = CharacterVersion(
          limit,
          name?.trim().isNotEmpty == true ? name!.trim() : suggestedTitle,
          whole,
          Map.of(source),
          DateTime.now(),
        );
        await store.saveVersion(version);
        map.versions.add(version);
        selected = version;
        await _cache();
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
      final version = selected;
      await store.move(id, point, version);
      (version?.positions ?? map.positions)[id] = point;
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
        402 =>
          'Claude indica que no hay saldo suficiente. Puedes reanudar el mapa cuando recargues.',
        429 => 'Límite diario de análisis alcanzado o libro no disponible.',
        413 =>
          'El bloque mínimo sigue sin caber. Se ha conservado el progreso anterior.',
        422 =>
          e.details is Map && e.details['error'] == 'refusal'
              ? 'Claude rechazó este bloque. Se ha conservado el progreso anterior.'
              : 'Claude no completó la respuesta. Puedes continuar desde el último bloque guardado.',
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
