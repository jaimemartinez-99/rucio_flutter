import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rucio_flutter/screens/discover_screen.dart';
import 'package:rucio_flutter/services/archive_search.dart';

void main() {
  test('Search keeps accents and special characters inside a single query', () {
    final site = ArchiveSearch.origin(' https://books.example/ ')!;
    final uri = ArchiveSearch.search(
      site,
      ' García & hijos #1 ',
      spanish: true,
    );
    expect(uri.origin, 'https://books.example');
    expect(uri.path, '/search');
    expect(uri.queryParameters, {
      'q': 'García & hijos #1',
      'ext': 'epub',
      'lang': 'es',
    });
    expect(
      ArchiveSearch.search(
        site,
        '123',
        spanish: false,
      ).queryParameters.containsKey('lang'),
      isFalse,
    );
  });

  test('Rejects credentials, insecure links and pasted download URLs', () {
    for (final input in [
      '',
      'http://books.example',
      'user:pass@books.example',
      'books.example/path',
      'books.example?key=x',
      'books.example#key',
      'javascript:alert(1)',
    ]) {
      expect(ArchiveSearch.origin(input), isNull, reason: input);
    }
  });

  for (final width in [360.0, 800.0, 1280.0]) {
    testWidgets('Discovery validates input at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: DiscoverScreen())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buscar en el navegador'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Introduce solo'), findsOneWidget);
      expect(find.textContaining('Escribe qué'), findsOneWidget);
      expect(find.text('Importar EPUB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
