import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:xml/xml.dart';

import '../config/supabase_client_provider.dart';
import '../models/book.dart';
import '../models/epub_metadata.dart';
import '../services/epub_metadata_service.dart';
import '../services/character_map_repository.dart';
import 'auth_provider.dart';

class BooksState {
  final List<Book> books;
  final bool isLoading;
  final String searchQuery;

  const BooksState({
    this.books = const [],
    this.isLoading = false,
    this.searchQuery = '',
  });

  BooksState withCompletion(String bookId, bool completed) {
    return copyWith(
      books: [
        for (final item in books)
          if (item.id == bookId)
            item.copyWith(isCompleted: completed)
          else
            item,
      ],
    );
  }

  BooksState copyWith({
    List<Book>? books,
    bool? isLoading,
    String? searchQuery,
  }) {
    return BooksState(
      books: books ?? this.books,
      isLoading: isLoading ?? this.isLoading,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

class BooksNotifier extends StateNotifier<BooksState> {
  final Ref _ref;

  BooksNotifier(this._ref) : super(const BooksState());

  SupabaseClient get _db {
    return _ref.read(supabaseClientProvider);
  }

  String? get _userId => Supabase.instance.client.auth.currentUser?.id;

  List<Book> get filteredBooks {
    final q = state.searchQuery.trim().toLowerCase();
    if (q.isEmpty) return state.books;
    return state.books.where((b) {
      return b.title.toLowerCase().contains(q) ||
          (b.author?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  Future<void> fetchBooks() async {
    final userId = _userId;
    if (userId == null) return;
    state = state.copyWith(isLoading: true);
    try {
      final response = await _db
          .from('books')
          .select()
          .eq('user_id', userId)
          .isFilter('epub_deleted_at', null)
          .order('created_at', ascending: false);

      final books = (response as List)
          .map((json) => Book.fromJson(json as Map<String, dynamic>))
          .toList();

      if (mounted && userId == _userId) {
        state = state.copyWith(books: books, isLoading: false);
      }
    } catch (_) {
      if (mounted) state = state.copyWith(isLoading: false);
    }
  }

  void searchBooks(String query) {
    state = state.copyWith(searchQuery: query);
  }

  Future<bool> uploadEpub() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['epub'],
      withData: true,
    );

    if (result == null || result.files.isEmpty || !mounted) return false;

    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Could not read the selected EPUB file.');
    }

    return await uploadBytes(bytes, file.name) != null;
  }

  Future<String?> uploadBytes(
    Uint8List bytes,
    String name, {
    bool fromCatalog = false,
  }) async {
    if (!mounted) return null;
    final metadata = await compute(_parseEpubMetadata, bytes);
    if (!mounted) return null;
    if (fromCatalog && metadata['digest'] == null) {
      throw const FormatException('El archivo no es un EPUB válido.');
    }
    final title = metadata['title'] ?? name.replaceAll('.epub', '');
    final author = metadata['author'];
    final coverBase64 = metadata['cover'];

    final userId = _userId;
    if (userId == null) return null;

    final fileName = fromCatalog ? "catalog-${metadata['digest']}.epub" : name;
    final storagePath = '$userId/$fileName';
    if (fromCatalog &&
        state.books.any((book) => book.filePath == storagePath)) {
      throw StateError('El libro ya está en tu biblioteca.');
    }
    final db = _db;
    await Supabase.instance.client.storage
        .from('libros')
        .uploadBinary(storagePath, bytes);

    final dbRow = {
      'user_id': userId,
      'title': title,
      'author': author,
      'cover_url': coverBase64,
      'file_path': storagePath,
      'file_size': bytes.length,
    };

    final row = await db.from('books').insert(dbRow).select('id').single();
    if (metadata['details'] case final EpubMetadata details) {
      await EpubMetadataService.rememberPages(row['id'] as String, details);
    }
    if (mounted) await fetchBooks();
    return row['id'] as String;
  }

  Future<void> setCompleted(Book book, bool completed) async {
    final userId = _userId;
    if (userId == null || userId != book.userId) {
      throw StateError('Inicia sesión para modificar el libro.');
    }
    await _db
        .from('books')
        .update({'is_completed': completed})
        .eq('id', book.id)
        .eq('user_id', userId)
        .select('id')
        .single();
    if (!mounted || userId != _userId) return;
    state = state.withCompletion(book.id, completed);
  }

  Future<void> removeEpub(Book book) async {
    final userId = _userId;
    if (userId == null || book.filePath == null) return;

    await Supabase.instance.client.storage.from('libros').remove([
      book.filePath!,
    ]);
    await _db
        .from('books')
        .update({
          'file_path': null,
          'file_size': null,
          'epub_deleted_at': DateTime.now().toIso8601String(),
        })
        .eq('id', book.id)
        .eq('user_id', userId);
    await fetchBooks();
  }

  Future<void> deleteBookPermanently(Book book) async {
    final userId = _userId;
    if (userId == null) return;

    await _db.from('books').delete().eq('id', book.id).eq('user_id', userId);
    await CharacterMapRepository.clear(userId, book.id).catchError((_) {});
    if (book.filePath != null) {
      await Supabase.instance.client.storage.from('libros').remove([
        book.filePath!,
      ]);
    }
    await fetchBooks();
  }

  static Map<String, Object?> _parseEpubMetadata(Uint8List bytes) {
    final result = <String, Object?>{};

    try {
      final archive = ZipDecoder().decodeBytes(bytes);

      String? rootfilePath;
      for (final file in archive) {
        if (file.isFile && file.name == 'META-INF/container.xml') {
          final content = utf8.decode(file.content as List<int>);
          final doc = XmlDocument.parse(content);
          final rootfile = doc.findAllElements('rootfile').firstOrNull;
          rootfilePath = rootfile?.getAttribute('full-path');
          break;
        }
      }

      if (rootfilePath == null) return result;

      for (final file in archive) {
        if (file.isFile && file.name == rootfilePath) {
          final content = utf8.decode(file.content as List<int>);
          final doc = XmlDocument.parse(content);
          final metadata = doc.findAllElements('metadata').firstOrNull;
          if (metadata != null) {
            if (doc.rootElement.localName == 'package' &&
                doc.findAllElements('spine').isNotEmpty) {
              result['digest'] = sha256.convert(bytes).toString();
            }
            result['title'] =
                _findElementText(metadata, 'dc:title') ??
                _findElementText(metadata, 'title');
            result['author'] =
                _findElementText(metadata, 'dc:creator') ??
                _findElementText(metadata, 'creator');
          }

          final opfDir = rootfilePath.contains('/')
              ? rootfilePath.substring(0, rootfilePath.lastIndexOf('/') + 1)
              : '';

          String? coverId;
          for (final meta in doc.findAllElements('meta')) {
            if (meta.getAttribute('name') == 'cover') {
              coverId = meta.getAttribute('content');
              break;
            }
          }

          String? coverHref;
          if (coverId != null) {
            for (final item in doc.findAllElements('item')) {
              if (item.getAttribute('id') == coverId) {
                coverHref = item.getAttribute('href');
                break;
              }
            }
          }

          if (coverHref == null) {
            for (final item in doc.findAllElements('item')) {
              final mediaType = item.getAttribute('media-type') ?? '';
              if (mediaType.startsWith('image/') &&
                  (item.getAttribute('id')?.toLowerCase().contains('cover') ??
                      false)) {
                coverHref = item.getAttribute('href');
                break;
              }
            }
          }

          if (coverHref != null) {
            final coverPath = opfDir + coverHref;
            for (final file in archive) {
              if (file.isFile &&
                  file.name.replaceAll('\\', '/') ==
                      coverPath.replaceAll('\\', '/')) {
                final coverBytes = file.content as List<int>;
                final ext = coverPath.split('.').last.toLowerCase();
                final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
                result['cover'] =
                    'data:$mime;base64,${base64Encode(coverBytes)}';
                break;
              }
            }
          }
          break;
        }
      }
      result['details'] = EpubMetadataService.parseArchive(
        archive,
        bytes.length,
      );
    } catch (_) {}

    return result;
  }

  static String? _findElementText(XmlElement parent, String tagName) {
    for (final node in parent.children) {
      if (node is XmlElement) {
        final local = node.localName;
        final prefixed = node.name.qualified;
        if (local == tagName ||
            prefixed == tagName ||
            local == tagName.split(':').last) {
          return node.innerText.trim();
        }
        final found = _findElementText(node, tagName);
        if (found != null) return found;
      }
    }
    return null;
  }
}

final booksProvider = StateNotifierProvider<BooksNotifier, BooksState>((ref) {
  ref.watch(authProvider.select((state) => state.user?.id));
  return BooksNotifier(ref);
});
