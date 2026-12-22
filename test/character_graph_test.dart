import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/widgets/character_graph.dart';

void main() {
  test('Placement respects pins and keeps connected people apart', () {
    final points = arrangeCast((
      ids: ['a', 'b', 'c'],
      links: [('a', 'c')],
      pinned: {'a': const Offset(5000, 5000)},
    ));
    expect(points['a'], const Offset(5000, 5000));
    expect((points['a']! - points['c']!).distance, greaterThan(145));
  });
  testWidgets('Interactive graph zooms, opens and drags people', (
    tester,
  ) async {
    String? selected;
    Offset? saved;
    final cast = Cast(const [
      CharacterEntry({'kind': 'person', 'person': 'a', 'description': 'Luz'}),
      CharacterEntry({'kind': 'person', 'person': 'b', 'description': 'Pablo'}),
      CharacterEntry({
        'kind': 'relationship',
        'person': 'a',
        'target': 'b',
        'category': 'family',
        'description': 'Hermana de',
      }),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CharacterGraph(
            cast: cast,
            positions: const {},
            open: (id) => selected = id,
            onMove: (id, p) => saved = p,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Luz'));
    expect(selected, 'a');
    await tester.tap(find.byTooltip('Acercar'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Luz'), const Offset(50, 30));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
  });
}
