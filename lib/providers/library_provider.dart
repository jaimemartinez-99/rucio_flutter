import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/supabase_client_provider.dart';
import '../models/book.dart';
import '../services/epub_metadata_service.dart';
import 'auth_provider.dart';
import 'books_provider.dart';

enum LibrarySort {
  added('Fecha de alta'),
  title('Título'),
  author('Autor'),
  highlights('Highlights');

  const LibrarySort(this.label);
  final String label;
}

class LibraryOptions {
  const LibraryOptions({
    this.shelves = false,
    this.sort = LibrarySort.added,
    this.ascending = false,
    this.columns = 0,
  });

  final bool shelves;
  final LibrarySort sort;
  final bool ascending;
  final int columns;

  int gridColumns(double width) {
    final initial = width > 900
        ? 4
        : width > 600
        ? 3
        : 2;
    return (columns == 0 ? initial : columns).clamp(1, maxColumns(width));
  }

  static int maxColumns(double width) => (width / 90).floor().clamp(1, 24);

  List<Book> ordered(List<Book> books, Map<String, int> counts) {
    String key(String? value) => (value ?? '')
        .trim()
        .toLowerCase()
        .replaceAll(RegExp('[áàäâ]'), 'a')
        .replaceAll(RegExp('[éèëê]'), 'e')
        .replaceAll(RegExp('[íìïî]'), 'i')
        .replaceAll(RegExp('[óòöô]'), 'o')
        .replaceAll(RegExp('[úùüû]'), 'u')
        .replaceAll('ñ', 'n\uffff');
    final titles = {for (final book in books) book.id: key(book.title)};
    final authors = {
      if (sort == LibrarySort.author)
        for (final book in books) book.id: key(book.author),
    };
    return [...books]..sort((a, b) {
      final title = titles[a.id]!.compareTo(titles[b.id]!);
      if (sort == LibrarySort.author &&
          authors[a.id]!.isEmpty != authors[b.id]!.isEmpty) {
        return authors[a.id]!.isEmpty ? 1 : -1;
      }
      final order = switch (sort) {
        LibrarySort.added => a.createdAt.compareTo(b.createdAt),
        LibrarySort.title => title,
        LibrarySort.author => authors[a.id]!.compareTo(authors[b.id]!),
        LibrarySort.highlights => (counts[a.id] ?? 0).compareTo(
          counts[b.id] ?? 0,
        ),
      };
      if (order != 0) return ascending ? order : -order;
      return title == 0 ? a.id.compareTo(b.id) : title;
    });
  }
}

class LibraryOptionsNotifier extends StateNotifier<LibraryOptions> {
  LibraryOptionsNotifier() : super(const LibraryOptions()) {
    _restore();
  }

  Future<void> _restore() async {
    final initial = state;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || !identical(initial, state)) return;
      state = LibraryOptions(
        shelves: prefs.getBool('library.shelves') ?? false,
        sort:
            LibrarySort.values
                .where((s) => s.name == prefs.getString('library.sort'))
                .firstOrNull ??
            LibrarySort.added,
        ascending: prefs.getBool('library.ascending') ?? false,
        columns: prefs.getInt('library.columns') ?? 0,
      );
    } catch (_) {}
  }

  Future<void> update({
    bool? shelves,
    LibrarySort? sort,
    bool? ascending,
    int? columns,
  }) async {
    final previous = state;
    final next = LibraryOptions(
      shelves: shelves ?? state.shelves,
      sort: sort ?? state.sort,
      ascending:
          ascending ??
          (sort == null || sort == state.sort
              ? state.ascending
              : sort == LibrarySort.title || sort == LibrarySort.author),
      columns: columns ?? state.columns,
    );
    if (previous.shelves == next.shelves &&
        previous.sort == next.sort &&
        previous.ascending == next.ascending &&
        previous.columns == next.columns) {
      return;
    }
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      await Future.wait([
        if (previous.shelves != next.shelves)
          prefs.setBool('library.shelves', next.shelves),
        if (previous.sort != next.sort)
          prefs.setString('library.sort', next.sort.name),
        if (previous.ascending != next.ascending)
          prefs.setBool('library.ascending', next.ascending),
        if (previous.columns != next.columns)
          prefs.setInt('library.columns', next.columns),
      ]);
    } catch (_) {}
  }
}

final libraryOptionsProvider =
    StateNotifierProvider<LibraryOptionsNotifier, LibraryOptions>(
      (ref) => LibraryOptionsNotifier(),
    );

final highlightCountsProvider = FutureProvider.autoDispose<Map<String, int>>((
  ref,
) async {
  final userId = ref.watch(authProvider.select((state) => state.user?.id));
  if (userId == null) return {};
  final rows = await ref
      .read(supabaseClientProvider)
      .from('books')
      .select('id, highlights(count)')
      .eq('user_id', userId)
      .eq('highlights.user_id', userId)
      .isFilter('epub_deleted_at', null);
  return {
    for (final row in rows)
      row['id'] as String:
          ((row['highlights'] as List).firstOrNull?['count'] as int?) ?? 0,
  };
});

final orderedBooksProvider = Provider.autoDispose<List<Book>>((ref) {
  ref.watch(booksProvider.select((state) => (state.books, state.searchQuery)));
  final (sort, ascending) = ref.watch(
    libraryOptionsProvider.select(
      (options) => (options.sort, options.ascending),
    ),
  );
  final counts = sort == LibrarySort.highlights
      ? ref.watch(
          highlightCountsProvider.select((result) => result.valueOrNull),
        )
      : null;
  return LibraryOptions(
    sort: sort,
    ascending: ascending,
  ).ordered(ref.read(booksProvider.notifier).filteredBooks, counts ?? const {});
});

class ShelfPages {
  const ShelfPages({
    this.counts = const {},
    this.busy = true,
    this.downloading = false,
  });

  final Map<String, int> counts;
  final bool busy;
  final bool downloading;
}

class ShelfPagesNotifier extends StateNotifier<ShelfPages> {
  ShelfPagesNotifier(this._ref, this._books) : super(const ShelfPages()) {
    _scan();
  }

  final Ref _ref;
  final List<Book> _books;

  Future<void> downloadMissing() => _scan(download: true);

  Future<void> _scan({bool download = false}) async {
    final counts = {...state.counts};
    state = ShelfPages(counts: state.counts, downloading: download);
    try {
      try {
        final prefs = await SharedPreferences.getInstance();
        for (final book in _books) {
          final pages = prefs.getInt('library.pages.${book.id}');
          if (pages != null) counts[book.id] = pages;
        }
      } catch (_) {}
      if (!mounted) return;
      if (!mapEquals(counts, state.counts)) {
        state = ShelfPages(counts: {...counts}, downloading: download);
      }
      for (final book in _books) {
        if (!mounted) return;
        if (counts.containsKey(book.id) || book.filePath == null) continue;
        try {
          final service = _ref.read(epubMetadataServiceProvider);
          final metadata = download
              ? await service.load(book)
              : await service.loadCached(book);
          if (!mounted || metadata == null) continue;
          counts[book.id] = metadata.pageCount ?? 0;
          if (download || counts.length % 8 == 0) {
            state = ShelfPages(counts: {...counts}, downloading: download);
          }
        } catch (_) {
          continue;
        }
      }
    } finally {
      if (mounted) {
        state = ShelfPages(
          counts: mapEquals(counts, state.counts) ? state.counts : counts,
          busy: false,
        );
      }
    }
  }
}

final shelfPagesProvider =
    StateNotifierProvider.autoDispose<ShelfPagesNotifier, ShelfPages>((ref) {
      ref.listen(booksProvider.select((state) => state.books), (
        previous,
        next,
      ) {
        if (previous == null ||
            previous.length != next.length ||
            next.indexed.any(
              (entry) =>
                  previous[entry.$1].id != entry.$2.id ||
                  previous[entry.$1].filePath != entry.$2.filePath,
            )) {
          ref.invalidateSelf();
        }
      });
      return ShelfPagesNotifier(ref, ref.read(booksProvider).books);
    });
