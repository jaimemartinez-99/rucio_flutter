import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rucio_flutter/screens/catalog_browser.dart';
import 'package:rucio_flutter/screens/discover_screen.dart';
import 'package:rucio_flutter/services/archive_search.dart';
import 'package:rucio_flutter/services/discovery_service.dart';

class _Discovery implements DiscoveryService {
  final calls = <String>[];
  @override
  Future<List<DiscoveryHit>> search(
    Catalog source,
    String query,
    bool spanish,
  ) async {
    calls.add('${source.name} $query $spanish');
    if (source == Catalog.anna) throw const ArchiveAccessDenied();
    return [(id: '2000', title: 'Don Quijote', author: 'Cervantes')];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Z-Library encodes the whole search as one segment with EPUB and Spanish filters',
    () {
      final uri = ArchiveSearch.zLibrary(
        ' García / Márquez & #1? ',
        spanish: true,
      );
      expect(uri.origin, 'https://z-lib.sk');
      expect(uri.pathSegments, ['s', 'García / Márquez & #1?', '']);
      expect(uri.queryParameters, {
        'extensions[]': 'EPUB',
        'languages[]': 'spanish',
      });
      expect(
        ArchiveSearch.zLibrary('Quijote', spanish: false).queryParameters,
        {'extensions[]': 'EPUB'},
      );
      expect(
        ArchiveSearch.zLibrary('  ', spanish: false).toString(),
        'https://z-lib.sk/',
      );
    },
  );

  test('Z-Library only uses catalog hosts for the homepage and searches', () {
    for (final host in ArchiveSearch.zLibraryHosts) {
      expect(
        ArchiveSearch.zLibrary('', host: host, spanish: false).toString(),
        'https://$host/',
      );
      final search = ArchiveSearch.zLibrary(
        'Un libro',
        host: host,
        spanish: true,
      );
      expect(search.origin, 'https://$host');
      expect(search.pathSegments, ['s', 'Un libro', '']);
      expect(search.queryParameters, {
        'extensions[]': 'EPUB',
        'languages[]': 'spanish',
      });
    }
    expect(
      () => ArchiveSearch.zLibrary('', host: 'z-lib.sk.example', spanish: true),
      throwsArgumentError,
    );
  });

  testWidgets(
    'Switching domains keeps filters and stores each catalog separately',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'discover.zLibraryHost': 'untrusted.example',
        'discover.archiveHost': ArchiveSearch.hosts.last,
      });
      const app = ProviderScope(child: MaterialApp(home: DiscoverScreen()));
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      expect(find.text('untrusted.example'), findsNothing);
      await tester.enterText(find.byType(TextFormField), 'Quijote');
      await tester.tap(find.text('Solo español'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ArchiveSearch.zLibraryHost));
      await tester.pumpAndSettle();
      await tester.tap(find.text('z-library.im').last);
      await tester.pumpAndSettle();
      expect(find.text('Quijote'), findsOneWidget);
      expect(
        tester.widget<FilterChip>(find.byType(FilterChip)).selected,
        isTrue,
      );
      await tester.tap(find.text('Buscar en Rucio'));
      await tester.pumpAndSettle();
      final browser = find.byType(CatalogBrowser);
      expect(
        tester.widget<CatalogBrowser>(browser).search,
        ArchiveSearch.zLibrary('Quijote', host: 'z-library.im', spanish: true),
      );
      Navigator.of(tester.element(browser)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Quijote'), findsOneWidget);
      await tester.tap(find.text('Anna’s Archive'));
      await tester.pumpAndSettle();
      expect(find.text(ArchiveSearch.hosts.last), findsOneWidget);
      await tester.tap(find.text('Gutenberg'));
      await tester.pumpAndSettle();
      expect(find.text('Dominio del catálogo'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      expect(find.text('z-library.im'), findsOneWidget);
    },
  );

  testWidgets(
    'A rejected archive search preserves the query for an explicit fallback',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final discovery = _Discovery();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [discoveryProvider.overrideWithValue(discovery)],
          child: const MaterialApp(home: DiscoverScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Abrir Z-Library'), findsOneWidget);
      expect(find.text('Consultar servidor'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, 'Quijote');
      await tester.pumpAndSettle();
      expect(find.text('Buscar en Rucio'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anna’s Archive'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, 'Quijote');
      await tester.tap(find.text('Solo español'));
      await tester.tap(find.text('Consultar servidor'));
      await tester.pumpAndSettle();
      expect(find.textContaining('rechazado'), findsOneWidget);
      expect(discovery.calls, ['anna Quijote true']);
      await tester.tap(find.text('Buscar en Gutenberg'));
      await tester.pumpAndSettle();
      expect(discovery.calls.last, 'gutenberg Quijote true');
      expect(find.text('Don Quijote'), findsOneWidget);
      expect(find.byTooltip('Añadir a mi biblioteca'), findsOneWidget);
    },
  );
  test('Search keeps accents and special characters inside a single query', () {
    final site = ArchiveSearch.origin(' https://annas-archive.gd/ ')!;
    final uri = ArchiveSearch.search(
      site,
      ' García & hijos #1 ',
      spanish: true,
    );
    expect(uri.origin, 'https://annas-archive.gd');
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
      'https://books.example',
      'https://annas-archive.gd.example',
      'http://annas-archive.gl',
      'https://user@annas-archive.pk',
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
      SharedPreferences.setMockInitialValues({
        'discover.archiveHost': 'untrusted.example',
      });
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: DiscoverScreen())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anna’s Archive'));
      await tester.pumpAndSettle();
      expect(find.text('untrusted.example'), findsNothing);
      expect(find.text(ArchiveSearch.hosts.first), findsOneWidget);
      await tester.tap(find.text('Buscar en Rucio'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Escribe qué'), findsOneWidget);
      expect(find.text('Importar EPUB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
