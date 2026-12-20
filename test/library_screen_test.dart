import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rucio_flutter/models/app_release.dart';
import 'package:rucio_flutter/models/book.dart';
import 'package:rucio_flutter/models/epub_metadata.dart';
import 'package:rucio_flutter/providers/app_update_provider.dart';
import 'package:rucio_flutter/providers/auth_provider.dart';
import 'package:rucio_flutter/providers/book_progresses_provider.dart';
import 'package:rucio_flutter/providers/books_provider.dart';
import 'package:rucio_flutter/providers/library_provider.dart';
import 'package:rucio_flutter/screens/library_screen.dart';
import 'package:rucio_flutter/services/app_update_service.dart';
import 'package:rucio_flutter/services/epub_metadata_service.dart';
import 'package:rucio_flutter/widgets/book_card.dart';
import 'package:rucio_flutter/widgets/book_progress_bar.dart';
import 'package:rucio_flutter/widgets/bookshelf.dart';
import 'package:rucio_flutter/widgets/rucio_loading.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Updates extends Fake implements AppUpdateService {
  int checks = 0;

  @override
  bool get isWindows => true;

  @override
  Future<AppInstallation> installation() async =>
      const AppInstallation(version: '1.0.6', buildNumber: 7);

  @override
  Future<AppRelease?> check(String userId, AppInstallation installed) async {
    checks++;
    return null;
  }
}

class _Auth extends StateNotifier<AppAuthState> implements AuthNotifier {
  _Auth() : super(const AppAuthState(isLoading: true));

  void ready() {
    state = const AppAuthState(
      user: User(
        id: 'user',
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '2026-01-01',
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Books extends BooksNotifier {
  _Books(super.ref);

  @override
  Future<void> fetchBooks() async {
    state = const BooksState(isLoading: true);
  }

  bool failCompletion = false;

  @override
  Future<void> setCompleted(Book book, bool completed) async {
    if (failCompletion) throw StateError('offline');
    state = state.withCompletion(book.id, completed);
  }

  void loaded(int count, {bool files = false}) {
    state = BooksState(
      books: List.generate(
        count,
        (i) => Book(
          id: '$i',
          userId: 'user',
          title: 'Libro $i',
          author: 'Autor $i',
          filePath: files ? 'user/$i.epub' : null,
          createdAt: DateTime(2026),
        ),
      ),
    );
  }
}

class _Metadata implements EpubMetadataService {
  final cachedChecks = <String>[];
  final downloads = <String>[];

  @override
  Future<EpubMetadata?> loadCached(Book book) async {
    cachedChecks.add(book.id);
    return book.id == '1' ? const EpubMetadata(pageCount: 150) : null;
  }

  @override
  Future<EpubMetadata> load(Book book) async {
    downloads.add(book.id);
    return const EpubMetadata(pageCount: 420);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Configurar biblioteca'));
    await tester.pumpAndSettle();
  }

  Future<void> closeSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Cerrar ajustes'));
    await tester.pumpAndSettle();
  }

  testWidgets('Windows checks at startup and the menu can check again', (
    tester,
  ) async {
    final auth = _Auth()..ready();
    final updates = _Updates();
    late _Books books;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith((ref) => auth),
          updateServiceProvider.overrideWithValue(updates),
          booksProvider.overrideWith((ref) => books = _Books(ref)),
          bookProgressesProvider.overrideWith((ref) async => {}),
        ],
        child: const MaterialApp(home: LibraryScreen()),
      ),
    );
    await tester.pump();
    books.loaded(0);
    await tester.pumpAndSettle();
    expect(updates.checks, 1);
    expect(find.text('Actualizaciones de Rucio'), findsNothing);
    await tester.tap(find.byTooltip('Opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buscar actualizaciones'));
    await tester.pumpAndSettle();
    expect(updates.checks, 2);
    expect(find.text('No hay actualizaciones disponibles.'), findsOneWidget);
    expect(find.text('Versión instalada: 1.0.6 (7)'), findsOneWidget);
  }, skip: !Platform.isWindows);

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    for (final shelves in [false, true]) {
      testWidgets('Completion and undo with $kind, shelves=$shelves', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({'library.shelves': shelves});
        final auth = _Auth()..ready();
        late _Books books;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((ref) => auth),
              updateServiceProvider.overrideWithValue(_Updates()),
              booksProvider.overrideWith((ref) => books = _Books(ref)),
              bookProgressesProvider.overrideWith((ref) async => {'0': 42.0}),
            ],
            child: const MaterialApp(home: LibraryScreen()),
          ),
        );
        await tester.pump();
        books.loaded(2);
        await tester.pumpAndSettle();
        final book = find.byKey(const ValueKey('0'));
        final container = ProviderScope.containerOf(tester.element(book));
        final pages = shelves
            ? container.read(shelfPagesProvider.notifier)
            : null;
        final before = container.read(booksProvider).books[1];

        Future<void> choose(String label) async {
          if (kind == PointerDeviceKind.mouse) {
            await tester.tap(book, kind: kind, buttons: kSecondaryMouseButton);
          } else {
            await tester.longPress(book);
          }
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        void checkProgress(bool completed) {
          final current = container.read(booksProvider).books;
          expect(Book.fromJson(current[0].toJson()).isCompleted, completed);
          expect(current[1], same(before));
          if (shelves) {
            expect(container.read(shelfPagesProvider.notifier), same(pages));
            final bar = tester.widget<FractionallySizedBox>(
              find.descendant(
                of: book,
                matching: find.byType(FractionallySizedBox),
              ),
            );
            expect(bar.widthFactor, completed ? 1 : .42);
            expect(
              (bar.child as ColoredBox).color,
              completed ? completedBookColor : isNot(completedBookColor),
            );
          } else {
            final bar = tester.widget<LinearProgressIndicator>(
              find.descendant(
                of: book,
                matching: find.byType(LinearProgressIndicator),
              ),
            );
            expect(bar.value, completed ? 1 : .42);
            expect(bar.color, completed ? completedBookColor : isNull);
          }
        }

        checkProgress(false);
        await choose('Marcar como completado');
        checkProgress(true);
        await choose('Desmarcar como completado');
        checkProgress(false);
        if (shelves && kind == PointerDeviceKind.touch) {
          final unread = find.byKey(const ValueKey('1'));
          await tester.longPress(unread);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Marcar como completado'));
          await tester.pumpAndSettle();
          final bar = tester.widget<FractionallySizedBox>(
            find.descendant(
              of: unread,
              matching: find.byType(FractionallySizedBox),
            ),
          );
          expect(bar.widthFactor, 1);
          expect((bar.child as ColoredBox).color, completedBookColor);
        }
        if (!shelves && kind == PointerDeviceKind.touch) {
          books.failCompletion = true;
          await choose('Marcar como completado');
          checkProgress(false);
          expect(find.textContaining('No se pudo guardar'), findsOneWidget);
        }
      });
    }
    testWidgets(
      'Double tap toggles layouts and a single tap opens a book with $kind',
      (tester) async {
        final auth = _Auth()..ready();
        late _Books books;
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const LibraryScreen()),
            GoRoute(
              path: '/reader/:id',
              builder: (_, state) =>
                  Text('Lector ${state.pathParameters['id']}'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((ref) => auth),
              updateServiceProvider.overrideWithValue(_Updates()),
              booksProvider.overrideWith((ref) => books = _Books(ref)),
              bookProgressesProvider.overrideWith((ref) async => {}),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump();
        books.loaded(2);
        await tester.pumpAndSettle();
        final book = find.byKey(const ValueKey('0'));
        final prefs = await SharedPreferences.getInstance();

        Future<void> doubleTap(Offset point) async {
          await tester.tapAt(point, kind: kind);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tapAt(point, kind: kind);
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
          expect(find.text('Lector 0'), findsNothing);
        }

        await doubleTap(tester.getCenter(book));
        expect(find.byType(Bookshelf), findsOneWidget);
        expect(prefs.getBool('library.shelves'), isTrue);
        await doubleTap(tester.getCenter(book));
        expect(find.byType(GridView), findsOneWidget);
        expect(prefs.getBool('library.shelves'), isFalse);
        await doubleTap(const Offset(720, 210));
        expect(find.byType(Bookshelf), findsOneWidget);
        if (kind == PointerDeviceKind.touch) {
          await doubleTap(const Offset(720, 210));
          expect(find.byType(GridView), findsOneWidget);
        }
        await tester.tapAt(tester.getCenter(book), kind: kind);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        expect(find.text('Lector 0'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Spines turn face out on their own shelf without moving books between rows',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final books = List.generate(
        12,
        (i) => Book(
          id: '$i',
          title: 'Libro $i',
          author: 'Autor',
          userId: 'user',
          createdAt: DateTime(2026),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Bookshelf(
              books: books,
              pages: const {},
              progress: const {},
              counts: null,
              controller: controller,
              onManage: (_) {},
            ),
          ),
        ),
      );
      final rotation = find.ancestor(
        of: find.text('Libro 1'),
        matching: find.byType(RotatedBox),
      );
      expect(tester.widget<RotatedBox>(rotation).quarterTurns, 3);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final nextBook = find.byKey(const ValueKey('11'));
      final nextRow = tester.getRect(nextBook);
      final original = tester.getRect(find.byKey(const ValueKey('1')));
      expect(find.byType(BookCover), findsNothing);
      expect(
        tester.getRect(find.byKey(const ValueKey('0'))).width,
        original.width,
      );
      expect(nextRow.width, original.width);
      expect(nextRow.top, greaterThan(original.bottom));
      final stationaryTitle = tester.widget<Text>(find.text('Libro 5'));
      for (final i in [0, 1, 10, 8, 2, 1]) {
        final item = find.byKey(ValueKey('$i'));
        final pointer = tester.getCenter(item);
        await mouse.moveTo(pointer);
        await tester.pumpAndSettle();
        expect(find.text('Libro $i · Autor'), findsNothing);
        final front = find.descendant(
          of: item,
          matching: find.byType(BookCover),
        );
        expect(tester.widget<BookCover>(front).fit, BoxFit.contain);
        expect(find.byType(BookCover), findsOneWidget);
        final rect = tester.getRect(item);
        expect(rect.contains(pointer), isTrue);
        expect(rect.width, greaterThan(original.width * 1.8));
        expect(rect.bottom, original.bottom);
        expect(rect.right, lessThanOrEqualTo(780.001));
        expect(tester.getRect(nextBook), nextRow);
        expect(
          tester.widget<Text>(find.text('Libro 5')),
          same(stationaryTitle),
        );
      }
      for (final i in [2, 3, 4, 5, 6, 7, 8, 9]) {
        await mouse.moveTo(tester.getCenter(find.byKey(ValueKey('$i'))));
        await tester.pump(const Duration(milliseconds: 32));
      }
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('9')),
          matching: find.byType(BookCover),
        ),
        findsOneWidget,
      );
      await mouse.moveTo(nextRow.center);
      await tester.pumpAndSettle();
      expect(find.byType(BookCover), findsOneWidget);
      expect(tester.getRect(nextBook).width, greaterThan(nextRow.width));
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(find.byType(BookCover), findsNothing);
      expect(tester.getRect(nextBook), nextRow);
      expect(tester.getRect(find.byKey(const ValueKey('1'))), original);
    },
  );

  test(
    'Density changes reuse the ordered collection and searches update it',
    () async {
      final container = ProviderContainer(
        overrides: [booksProvider.overrideWith(_Books.new)],
      );
      addTearDown(container.dispose);
      final books = container.read(booksProvider.notifier) as _Books;
      books.loaded(90);
      final options = container.read(libraryOptionsProvider.notifier);
      final results = container.listen(orderedBooksProvider, (_, _) {});
      final first = results.read();
      await options.update(columns: 6);
      expect(results.read(), same(first));
      await options.update(shelves: true);
      expect(results.read(), same(first));
      await options.update(sort: LibrarySort.title, ascending: false);
      expect(results.read().first.title, 'Libro 9');
      books.searchBooks('Autor 79');
      expect(results.read().single.title, 'Libro 79');
    },
  );

  testWidgets(
    'Restores the layout and downloads only missing books on request',
    (tester) async {
      final options = LibraryOptionsNotifier();
      await options.update(shelves: true, sort: LibrarySort.author, columns: 5);
      options.dispose();
      await EpubMetadataService.rememberPages(
        '0',
        const EpubMetadata(pageCount: 78),
      );
      final auth = _Auth()..ready();
      final metadata = _Metadata();
      late _Books books;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => auth),
            updateServiceProvider.overrideWithValue(_Updates()),
            booksProvider.overrideWith((ref) => books = _Books(ref)),
            bookProgressesProvider.overrideWith((ref) async => {}),
            epubMetadataServiceProvider.overrideWithValue(metadata),
          ],
          child: const MaterialApp(home: LibraryScreen()),
        ),
      );
      await tester.pump();
      books.loaded(3, files: true);
      await tester.pumpAndSettle();
      Bookshelf shelf() => tester.widget<Bookshelf>(find.byType(Bookshelf));
      expect(shelf().pages, {'0': 78, '1': 150});
      expect(metadata.cachedChecks, ['1', '2']);
      expect(metadata.downloads, isEmpty);
      await openSettings(tester);
      expect(find.text('Autor'), findsOneWidget);
      expect(find.text('Ascendente'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.cloud_download_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(metadata.downloads, isEmpty);
      await tester.tap(find.byIcon(Icons.cloud_download_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Descargar'));
      await tester.pumpAndSettle();
      expect(metadata.downloads, ['2']);
      expect(shelf().pages, {'0': 78, '1': 150, '2': 420});
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      await tester.pumpAndSettle();
      await closeSettings(tester);
      final layout =
          tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      expect(layout.crossAxisCount, 5);
    },
  );

  test(
    'Sorts Spanish titles, authors and highlight totals without changing the source',
    () {
      Book book(String id, String? author) => Book(
        id: id,
        title: id,
        userId: 'user',
        author: author,
        createdAt: DateTime(2026),
      );
      final books = [
        book('Ñandú', null),
        book('Oro', 'Ángel'),
        book('Nube', 'Zoe'),
        book('árbol', 'Elena'),
      ];
      List<String> sorted(LibrarySort sort, bool ascending) => LibraryOptions(
        sort: sort,
        ascending: ascending,
      ).ordered(books, {'Nube': 10, 'Oro': 3}).map((b) => b.id).toList();
      expect(sorted(LibrarySort.title, true), [
        'árbol',
        'Nube',
        'Ñandú',
        'Oro',
      ]);
      expect(sorted(LibrarySort.author, false), [
        'Nube',
        'árbol',
        'Oro',
        'Ñandú',
      ]);
      expect(sorted(LibrarySort.highlights, false), [
        'Nube',
        'Oro',
        'árbol',
        'Ñandú',
      ]);
      expect(sorted(LibrarySort.highlights, true), [
        'árbol',
        'Ñandú',
        'Oro',
        'Nube',
      ]);
      expect(books.first.title, 'Ñandú');
    },
  );

  for (final width in [320.0, 390.0, 1200.0]) {
    testWidgets(
      'Switches layouts, changes density and sorts highlights at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({
          'library.pages.1': 40,
          'library.pages.2': 850,
        });
        final auth = _Auth()..ready();
        late _Books books;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith((ref) => auth),
              updateServiceProvider.overrideWithValue(_Updates()),
              booksProvider.overrideWith((ref) => books = _Books(ref)),
              bookProgressesProvider.overrideWith((ref) async => {'1': 42.0}),
              highlightCountsProvider.overrideWith(
                (ref) async => {'4': 13, '2': 8},
              ),
            ],
            child: const MaterialApp(home: LibraryScreen()),
          ),
        );
        await tester.pump();
        books.loaded(9);
        await tester.pumpAndSettle();
        int columns() =>
            (tester.widget<GridView>(find.byType(GridView)).gridDelegate
                    as SliverGridDelegateWithFixedCrossAxisCount)
                .crossAxisCount;
        final initial = columns();
        expect(find.byIcon(Icons.shelves), findsNothing);
        expect(find.byType(Slider), findsNothing);
        await openSettings(tester);
        await tester.drag(find.byType(Slider), Offset(width, 0));
        await tester.pumpAndSettle();
        expect(columns(), greaterThan(initial));
        await tester.tap(find.text('Auto'));
        await tester.pumpAndSettle();
        expect(columns(), initial);
        await tester.tap(find.byIcon(Icons.shelves));
        await tester.pumpAndSettle();
        await closeSettings(tester);
        expect(find.byType(Bookshelf), findsOneWidget);
        expect(
          tester.getRect(find.byKey(const ValueKey('2'))).width,
          greaterThan(tester.getRect(find.byKey(const ValueKey('1'))).width),
        );
        await tester.longPress(find.byKey(const ValueKey('1')));
        await tester.pumpAndSettle();
        expect(find.text('Información del libro'), findsOneWidget);
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        await openSettings(tester);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Highlights'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Bookshelf>(find.byType(Bookshelf)).books.first.id,
          '4',
        );
        expect(find.text('13'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.grid_view_rounded));
        await tester.pumpAndSettle();
        expect(
          tester.widget<BookCard>(find.byType(BookCard).first).highlightCount,
          13,
        );
        await tester.tap(find.text('Descendente'));
        await tester.pumpAndSettle();
        await closeSettings(tester);
        expect(
          tester.widget<BookCard>(find.byType(BookCard).first).highlightCount,
          0,
        );
        await tester.enterText(find.byType(TextField), 'Autor 4');
        await tester.pumpAndSettle();
        expect(find.byType(BookCard), findsOneWidget);
        expect(find.text('Libro 4'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Library waits for auth and books and keeps the header color while scrolling',
    (tester) async {
      final auth = _Auth();
      late _Books books;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => auth),
            updateServiceProvider.overrideWithValue(_Updates()),
            booksProvider.overrideWith((ref) => books = _Books(ref)),
            bookProgressesProvider.overrideWith((ref) async => {}),
          ],
          child: const MaterialApp(home: LibraryScreen()),
        ),
      );
      expect(find.byType(RucioLoading), findsOneWidget);
      auth.ready();
      await tester.pump();
      expect(find.byType(RucioLoading), findsOneWidget);
      books.loaded(0);
      await tester.pump();
      expect(find.textContaining('Tu biblioteca está vacía'), findsOneWidget);
      books.loaded(20);
      await tester.pumpAndSettle();
      Material header() => tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byType(Material),
            )
            .first,
      );
      final before = header();
      await tester.drag(find.byType(GridView), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(header().color, before.color);
      expect(header().elevation, before.elevation);
      expect(header().surfaceTintColor, Colors.transparent);
    },
  );
}
