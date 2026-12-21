import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/providers/character_map_provider.dart';
import 'package:rucio_flutter/services/character_map_repository.dart';
import 'character_document_test.dart' show document;

class MemoryStore implements CharacterStore {
  final saved = CharacterMap();
  bool disconnected = false;
  int calls = 0;
  bool failSecond = true;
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
    calls++;
    if (failSecond && calls == 2) throw Exception();
    return {
      'entries': [
        if (calls == 1) ...[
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
  context: () async => document([text]).context,
  resolve: (refs) async => [for (final r in refs) 'epubcfi(${r['offset']})'],
);

const sample = 'Luz, hermana de Pablo, se muda a Madrid.';

void main() {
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
    },
  );
}
