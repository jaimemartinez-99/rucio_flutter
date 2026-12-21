import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/services/character_extraction.dart';
import 'character_document_test.dart' show document;

void main() {
  final doc = document(['Capítulo IV\n\nLuz se mudó a Barcelona.']);
  final block = doc.pending(0).single;
  final validator = CharacterExtraction(
    doc,
    (refs) async => [for (final r in refs) 'epubcfi(${r['offset']})'],
  );
  const name = {
    'kind': 'person',
    'person': 'n1',
    'description': 'Luz',
    'quote': 'Luz',
    'passage': 0,
  };
  const event = {
    'kind': 'event',
    'person': 'n1',
    'description': 'Luz se mudó.',
    'quote': 'se mudó',
    'passage': 0,
  };
  const usage = {'input': 500, 'output': 300};
  test('Evidence must belong to a real character and a real passage', () async {
    final result = await validator.validate(block, [], {
      'entries': [
        event,
        name,
        event,
        {...event, 'person': 'unknown'},
        {...event, 'quote': 'inventada'},
        {...event, 'passage': 1},
        {...event, 'kind': 'relationship', 'target': 'n2'},
      ],
      'usage': usage,
    });
    expect(result.entries, hasLength(2));
    expect(result.entries.last.person, result.entries.first.person);
    expect(result.entries.last.reference, 'Cap. 4');
    expect(result.entries.last.cfi, 'epubcfi(17)');
    expect(result.usage['rejected'], 4);
  });
  test('Never advance when all evidence is fabricated', () {
    expect(
      validator.validate(block, [], {
        'entries': [
          {...name, 'quote': 'Falso'},
        ],
        'usage': usage,
      }),
      throwsFormatException,
    );
  });
}
