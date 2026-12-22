import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/providers/character_map_provider.dart';
import 'package:rucio_flutter/services/character_map_repository.dart';
import 'character_document_test.dart' show document;

class MemoryStore implements CharacterStore {
  final saved = CharacterMap();
  bool disconnected = false;
  int calls = 0;
  final failures = <FunctionException>[];
  final texts = <String>[];
  final requests = <Json>[];
  final savedAtRequest = <int>[];
  bool failSecond = true;
  final unverifiable = <int>{};
  Json? local;

  @override
  Future<CharacterMap> load() async {
    if (disconnected) throw Exception();
    return CharacterMap.fromJson(saved.toJson());
  }

  @override
  Future<void> cache(CharacterMap map) async {
    local = map.toJson();
  }

  @override
  Future<CharacterMap?> cached() async =>
      local == null ? null : CharacterMap.fromJson(local!);
  @override
  Future<void> append(CharacterBlock block) async {
    saved.blocks.add(block);
  }

  @override
  Future<void> saveVersion(CharacterVersion version) async {
    saved.versions.add(version);
  }

  @override
  Future<void> move(String id, Offset point, CharacterVersion? version) async {
    saved.positions[id] = point;
  }

  @override
  Future<Json> extract(Json input) async {
    requests.add(input);
    savedAtRequest.add(saved.blocks.length);
    calls++;
    texts.add((input['passages'] as List).map((p) => p['text']).join());
    if (failures.isNotEmpty) throw failures.removeAt(0);
    if (failSecond && calls == 2) throw Exception();
    return {
      'entries': [
        if (unverifiable.contains(calls))
          {
            'kind': 'person',
            'person': 'n1',
            'description': 'Inventado',
            'quote': 'Inventado',
            'passage': 0,
          }
        else if (calls == 1) ...[
          {
            'kind': 'person',
            'person': 'n1',
            'description': 'Luz',
            'passage': 0,
            'quote': 'Luz',
          },
          {
            'kind': 'person',
            'person': 'n2',
            'description': 'Pablo',
            'passage': 0,
            'quote': 'Pablo',
          },
          {
            'kind': 'relationship',
            'person': 'n1',
            'target': 'n2',
            'category': 'family',
            'description': 'Hermana de',
            'passage': 0,
            'quote': 'hermana de Pablo',
          },
          {
            'kind': 'event',
            'person': 'n1',
            'description': 'Se muda a Madrid.',
            'passage': 0,
            'quote': 'se muda a Madrid',
          },
        ],
      ],
      'usage': {'input': 150, 'output': 60},
    };
  }
}

CharacterSession session(String text) => (
  book: 'book',
  completedBook: false,
  context: (_) async => document([text]).context,
  resolver: (_) =>
      (refs) async => [for (final r in refs) 'epubcfi(${r['offset']})'],
);

const sample = 'Luz, hermana de Pablo, se muda a Madrid.';

void main() {
  test(
    'Prefetch keeps paid calls sequential and includes the last saved facts',
    () async {
      final store = MemoryStore()..failSecond = false;
      final controller = CharacterMapController(
        session('$sample ${"En la orilla caminaba Luz. " * 970}'),
        store,
      );
      addTearDown(controller.dispose);
      final estimates = <Duration>[];
      controller.addListener(() {
        final remaining = controller.remaining;
        if (remaining != null) estimates.add(remaining);
      });
      await controller.load();
      await controller.generate();
      expect(controller.error, isNull);
      expect(store.savedAtRequest, [0, 1, 2]);
      expect(store.requests.first['known'], isEmpty);
      expect(store.requests[1]['known'].toString(), contains('Luz'));
      expect(store.requests[1]['profiles'].toString(), contains('Madrid'));
      expect(estimates, hasLength(2));
      expect(controller.remaining, isNull);
      for (final block in store.saved.blocks) {
        expect(
          block.usage.keys,
          containsAll(['prepare_ms', 'request_ms', 'validate_ms']),
        );
      }
    },
  );
  test(
    'Resumes at block 19, splits unverified evidence once, omits fabricated claims and saves the rest',
    () async {
      final store = MemoryStore()
        ..failSecond = false
        ..unverifiable.addAll([1, 2, 3]);
      const part = 'El viento bajaba de las montañas. ';
      final chapter = part * 300;
      for (var i = 0; i < 18; i++) {
        store.saved.blocks.add(
          CharacterBlock(
            i * chapter.length,
            (i + 1) * chapter.length,
            CharacterBlock.fingerprint(chapter),
            [],
            {'usd': 0.0},
          ),
        );
      }
      final tail = part * 820;
      final state = CharacterMapController(session(chapter * 18 + tail), store);
      await state.load(wholeBook: true);
      expect(state.resuming, isTrue);
      final remaining = state.pending.length;
      await state.generate();
      expect(state.error, isNull);
      expect(state.splits, 1);
      expect(state.unverified, 2);
      expect(state.rejected, 2);
      expect(state.entries, isEmpty);
      expect(state.completed, 18 + remaining + 1);
      expect(store.texts.skip(1).join(), tail);
      expect(store.calls, remaining + 2);
      expect(state.spent, closeTo(store.calls * 0.000045, 1e-10));
      expect(
        store.saved.versions.single.end,
        chapter.length * 18 + tail.length,
      );
      await state.load(wholeBook: true);
      expect(state.pending, isEmpty);
      expect(state.unverified, 2);
    },
  );
  test(
    'Insufficient credits leave the cursor in place and never retry automatically',
    () async {
      final store = MemoryStore()
        ..failures.add(
          const FunctionException(status: 402, details: {'error': 'credits'}),
        );
      final state = CharacterMapController(session(sample * 90), store);
      await state.load();
      await state.generate();
      expect(state.error, contains('saldo'));
      expect(store.calls, 1);
      expect(state.map.cursor, 0);
      expect(state.splits, 0);
    },
  );
  test(
    'Full book splits a rejected input then a truncated response and reuses the saved prefix',
    () async {
      final source = sample + ' Al volver a casa. ' * 1400;
      final store = MemoryStore()
        ..failSecond = false
        ..failures.addAll(const [
          FunctionException(status: 413, details: {'error': 'size'}),
          FunctionException(
            status: 422,
            details: {'error': 'max_tokens', 'input': 5300, 'output': 8192},
          ),
        ]);
      final state = CharacterMapController(session(source), store);
      await state.load(wholeBook: true);
      final estimate = state.estimate;
      await state.generate('Cumbres');
      expect(state.error, isNull);
      expect(store.texts.skip(2).join(), source);
      expect(state.map.cursor, source.length);
      expect(state.splits, 2);
      expect(state.spent, lessThan(estimate));
      expect(state.spent, greaterThan(.004));
      expect(state.selected!.title, 'Cumbres');
      final before = store.calls;
      await state.load(wholeBook: true);
      await state.generate();
      expect(store.calls, before);
    },
  );
  test('Refusals never cause automatic retries', () async {
    final store = MemoryStore()
      ..failures.add(
        const FunctionException(status: 422, details: {'error': 'refusal'}),
      );
    final state = CharacterMapController(session(sample * 90), store);
    await state.load();
    await state.generate();
    expect(store.calls, 1);
    expect(state.error, contains('rechazó'));
    expect(state.map.cursor, 0);
  });
  test(
    'Named maps keep independent content, selection and pins with no extra calls',
    () async {
      final store = MemoryStore()..failSecond = false;
      final first = CharacterMapController(
        session('Capítulo IV\n\n$sample'),
        store,
      );
      await first.load();
      expect(first.suggestedTitle, 'Mapa hasta capítulo 4');
      await first.generate();
      final second = CharacterMapController(
        session('Capítulo IV\n\n$sample\n\nCapítulo V\n\nAlgo más.'),
        store,
      );
      await second.load(wholeBook: true);
      expect(store.calls, 1);
      expect(second.selected!.title, 'Mapa hasta capítulo 4');
      await second.generate('Mi mapa completo');
      expect(second.selected!.whole, true);
      await second.move('p0_0', const Offset(5, 6));
      expect(second.selected!.positions, isNotEmpty);
      second.openVersion(second.map.versions.first);
      expect(second.selected!.positions, isEmpty);
      expect(second.visibleEnd, first.limit);
      expect(second.canCreate, false);
      await second.generate();
      expect(store.calls, 2);
      expect(store.saved.versions, hasLength(2));
    },
  );
  test(
    'Only committed blocks survive failure and re-opening never charges twice',
    () async {
      final store = MemoryStore();
      final input = session(sample + ' Otra frase.' * 1300);
      final first = CharacterMapController(input, store);
      await first.load();
      await first.generate();
      expect(first.error, isNotNull);
      expect(store.saved.blocks, hasLength(1));
      final second = CharacterMapController(input, store);
      await second.load();
      expect(second.entries, hasLength(4));
      expect(second.pending, hasLength(1));
      await second.generate();
      await second.generate();
      expect(second.error, isNull);
      expect(store.calls, 3);
      expect(store.saved.blocks, hasLength(2));
      store.disconnected = true;
      final offline = CharacterMapController(input, store);
      await offline.load();
      expect(offline.offline, isTrue);
      expect(offline.entries, hasLength(4));
      final earlier = CharacterMapController(session('Luz'), store);
      await earlier.load();
      expect(earlier.entries, isEmpty);
      expect(earlier.rewound, isTrue);
      earlier.openVersion(earlier.map.versions.single);
      expect(earlier.entries, isEmpty);
      earlier.openVersion(earlier.map.versions.single, confirmedLater: true);
      expect(earlier.entries, hasLength(4));
      expect(store.calls, 3);
    },
  );
}
