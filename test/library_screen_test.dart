import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/book.dart';
import 'package:rucio_flutter/providers/auth_provider.dart';
import 'package:rucio_flutter/providers/book_progresses_provider.dart';
import 'package:rucio_flutter/providers/books_provider.dart';
import 'package:rucio_flutter/screens/library_screen.dart';
import 'package:rucio_flutter/widgets/rucio_loading.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  void loaded(int count) {
    state = BooksState(
      books: List.generate(
        count,
        (i) => Book(
          id: '$i',
          userId: 'user',
          title: 'Libro $i',
          createdAt: DateTime(2026),
        ),
      ),
    );
  }
}

void main() {
  testWidgets(
    'Library waits for auth and books and keeps the header color while scrolling',
    (tester) async {
      final auth = _Auth();
      late _Books books;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => auth),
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
