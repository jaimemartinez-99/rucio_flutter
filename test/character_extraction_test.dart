import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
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
  test(
    'La filiación explícita puede introducir una homónima sin fusionar sus fichas',
    () async {
      const quote = 'Luz llamó Luz a su hija.';
      final book = document([quote]);
      final result =
          await CharacterExtraction(
            book,
            (refs) async => List.filled(refs.length, 'epubcfi(1)'),
          ).validate(
            book.pending(0).single,
            [
              const CharacterEntry({
                'kind': 'person',
                'person': 'a',
                'description': 'Luz',
                'at': 0,
              }),
            ],
            {
              'entries': [
                {...name, 'quote': quote, 'distinct_from': 'a'},
                {
                  ...event,
                  'kind': 'relationship',
                  'target': 'a',
                  'role': 'child',
                  'description': 'Hija de',
                  'quote': quote,
                },
                {
                  ...event,
                  'kind': 'relationship',
                  'target': 'a',
                  'role': 'parent',
                  'description': 'Hija de',
                  'quote': quote,
                },
                {...name, 'person': 'n2', 'distinct_from': 'a'},
                {
                  ...name,
                  'person': 'n3',
                  'distinct_from': 'missing',
                  'quote': quote,
                },
              ],
              'usage': usage,
            },
          );
      final child = result.entries.singleWhere(
        (e) => e.kind == Discovery.person,
      );
      final link = result.entries.singleWhere(
        (e) => e.kind == Discovery.relationship,
      );
      expect(child.person, isNot('a'));
      expect(link.person, child.person);
      expect(link.target, 'a');
      expect(link.data['role'], 'child');
      expect(result.usage['rejected'], 3);
    },
  );
  test(
    'El nombre por sí solo no reasigna un evento a una ficha anterior',
    () async {
      final result = await validator.validate(
        block,
        [
          const CharacterEntry({
            'kind': 'person',
            'person': 'a',
            'description': 'Luz',
            'at': 0,
          }),
        ],
        {
          'entries': [
            name,
            event,
            {...event, 'person': 'a', 'description': 'Dato explícito'},
          ],
          'usage': usage,
        },
      );
      expect(result.entries.single.description, 'Dato explícito');
      expect(result.usage['rejected'], 2);
    },
  );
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
  test(
    'Recovers the exact EPUB quote with normalized whitespace and punctuation only inside this block',
    () async {
      final book = document([
        'Luz',
        'Antes. —Dijo: «Buenos\n\ndías» y salió.',
        'Después.',
      ]);
      final response =
          await CharacterExtraction(
            book,
            (refs) async => [
              for (final ref in refs)
                'epubcfi(${ref['section']}/${ref['offset']})',
            ],
          ).validate(book.pending(0).single, [], {
            'entries': [
              name,
              {...event, 'quote': '-Dijo: "Buenos días"'},
            ],
            'usage': usage,
          });
      final found = response.entries.last;
      expect(found.cfi, 'epubcfi(1/7)');
      expect(found.quote, '—Dijo: «Buenos\n\ndías»');
      expect(found.at, book.text.indexOf(' y salió'));
    },
  );
  test('A mismatched passage must not select an ambiguous quote', () async {
    final book = document(['Luz', 'Vuelve a casa.', 'Vuelve a casa.']);
    final response =
        await CharacterExtraction(
          book,
          (refs) async => ['epubcfi(0)'],
        ).validate(book.pending(0).single, [], {
          'entries': [
            name,
            {...event, 'quote': 'Vuelve a casa.'},
          ],
          'usage': usage,
        });
    expect(response.entries, hasLength(1));
    expect(response.usage['rejected'], 1);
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
