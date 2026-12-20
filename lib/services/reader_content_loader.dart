import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_client_provider.dart';
import '../models/book.dart';
import '../providers/books_provider.dart';
import 'cache_service.dart';

class ReaderContent {
  const ReaderContent({required this.html, this.server, this.book});

  final String html;
  final HttpServer? server;
  final Book? book;

  Future<void> dispose() async {
    await server?.close(force: true);
  }
}

class ReaderContentLoader {
  ReaderContentLoader({
    required this.client,
    required this.database,
    this.library,
  });

  final List<Book> Function()? library;
  late final Future<String> _template = _loadTemplate();

  final SupabaseClient client;
  final SupabaseClient database;
  final _cache = CacheService();

  Future<ReaderContent> load(String bookId) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('Tu sesión ha caducado. Inicia sesión de nuevo.');
    }
    final cachedBook = library
        ?.call()
        .where((b) => b.id == bookId && b.userId == userId)
        .firstOrNull;
    final book =
        cachedBook ??
        Book.fromJson(
          await database
              .from('books')
              .select(
                'id,user_id,title,author,file_path,file_size,created_at,epub_deleted_at,is_completed',
              )
              .eq('id', bookId)
              .eq('user_id', userId)
              .single(),
        );
    final filePath = book.filePath;
    if (filePath == null) throw StateError('Este EPUB ya no está disponible.');

    var epubPath = await _cache.getCachedEpubPath(bookId);
    if (epubPath == null) {
      final url = await client.storage
          .from('libros')
          .createSignedUrl(filePath, 3600);
      epubPath = await _cache.downloadAndCache(bookId, url);
    }
    final content = await loadCachedEpub(epubPath);
    return ReaderContent(
      html: content.html,
      server: content.server,
      book: book,
    );
  }

  Future<ReaderContent> loadCachedEpub(String epubPath) async {
    if (await File(epubPath).length() == 0) {
      throw StateError('El EPUB descargado está vacío.');
    }
    final template = await _template;
    final local = await _cache.serveEpub(epubPath);
    final html = template.replaceFirst(
      '{{{EPUB_URL_JSON}}}',
      jsonEncode(local.url),
    );
    return ReaderContent(html: html, server: local.server);
  }

  Future<String> _loadTemplate() async {
    final sources = await Future.wait([
      rootBundle.loadString('assets/reader.html'),
      rootBundle.loadString('assets/epubjs/jszip.min.js'),
      rootBundle.loadString('assets/epubjs/epub.min.js'),
      rootBundle.loadString('assets/epubjs/footnotes.js'),
      rootBundle.loadString('assets/epubjs/audiorucio.js'),
      rootBundle.loadString('assets/epubjs/navigation.js'),
      rootBundle.loadString('assets/epubjs/claude_context.js'),
    ]);
    return sources[0]
        .replaceFirst('{{{JSZIP_SOURCE}}}', sources[1])
        .replaceFirst('{{{EPUBJS_SOURCE}}}', sources[2])
        .replaceFirst('{{{FOOTNOTES_SOURCE}}}', sources[3])
        .replaceFirst('{{{AUDIORUCIO_SOURCE}}}', sources[4])
        .replaceFirst('{{{NAVIGATION_SOURCE}}}', sources[5])
        .replaceFirst('{{{CLAUDE_CONTEXT_SOURCE}}}', sources[6])
        .replaceFirst('{{{EPUB_DATA_JSON}}}', 'null');
  }
}

final readerContentLoaderProvider = Provider<ReaderContentLoader>((ref) {
  return ReaderContentLoader(
    client: Supabase.instance.client,
    database: ref.read(supabaseClientProvider),
    library: () => ref.read(booksProvider).books,
  );
});
