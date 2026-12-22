import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/widgets/character_graph.dart';

CharacterEntry link(
  String person,
  String target,
  String description,
  int at, {
  String? quote,
  bool inferred = false,
}) => CharacterEntry({
  'kind': 'relationship',
  'person': person,
  'target': target,
  'description': description,
  'at': at,
  'quote': quote ?? 'Cita $at',
  'inferred': inferred,
});

void main() {
  test('Dos homónimas mantienen su identidad y sus vínculos por separado', () {
    final marriage = link('b', 'a', 'Marido de', 2);
    final mistake = link('b', 'a', 'Padre de', 3);
    final daughter = link('c', 'b', 'Hija de', 4);
    final cast = Cast([
      for (final id in ['a', 'c'])
        CharacterEntry({'kind': 'person', 'person': id, 'description': 'Ana'}),
      link('a', 'b', 'Casada con', 1),
      marriage,
      mistake,
      daughter,
    ]);
    expect(cast.names.values, ['Ana · 1', 'Ana · 2']);
    expect(cast.latest, {'a/b': marriage, 'b/c': daughter});
    expect(cast.relations.review, {mistake});
    expect(cast.about('b'), contains(mistake));
  });
  test('Una cita duplicada o inferida no desempata parentescos contrarios', () {
    final cast = Cast([
      link('a', 'b', 'Hijo de', 1),
      link('b', 'a', 'Padre de', 2, quote: '  CITA 1 '),
      link('b', 'a', 'Padre de', 1, quote: 'Otro fragmento'),
      link('a', 'b', 'Hijo de', 3, inferred: true),
      link('a', 'b', 'Padre de', 4),
    ]);
    expect(cast.latest, isEmpty);
    expect(cast.relations.review, hasLength(5));
  });
  test(
    'La dirección inversa es compatible y las relaciones no familiares evolucionan',
    () {
      final daughter = link('a', 'b', 'Hija de', 2);
      final rival = link('c', 'a', 'Rival de', 4);
      final cast = Cast([
        link('b', 'a', 'Madre de', 1),
        daughter,
        link('a', 'c', 'Amiga de', 3),
        rival,
      ]);
      expect(cast.latest, {'a/b': daughter, 'a/c': rival});
      expect(cast.relations.review, isEmpty);
    },
  );
}
