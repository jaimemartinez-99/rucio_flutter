import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/book.dart';
import 'rucio_loading.dart';

class BookCard extends StatelessWidget {
  final Book book;
  final double progress;
  final int? highlightCount;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const BookCard({
    super.key,
    required this.book,
    this.progress = 0,
    this.highlightCount,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap ?? () => context.go('/reader/${book.id}'),
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: const Color(0xFF252336),
                    padding: const EdgeInsets.all(6),
                    child: BookCover(
                      book: book,
                      placeholder: _placeholder(context),
                    ),
                  ),
                  if (highlightCount case final count?)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: HighlightBadge(count: count),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (book.author != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      book.author!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withAlpha(150),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress.clamp(0, 100) / 100,
                      minHeight: 3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.book_outlined,
          size: 48,
          color: Theme.of(context).colorScheme.onSurface.withAlpha(80),
        ),
      ),
    );
  }
}

class BookCover extends StatefulWidget {
  const BookCover({
    super.key,
    required this.book,
    required this.placeholder,
    this.fit = BoxFit.contain,
    this.cacheWidth = 480,
    this.loading = const RucioLoading(size: 48),
  });

  final Book book;
  final Widget placeholder;
  final BoxFit fit;
  final int cacheWidth;
  final Widget loading;

  @override
  State<BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<BookCover> {
  static final _covers = <Book, Future<Uint8List?>>{};
  Future<Uint8List?>? _cover;

  @override
  void initState() {
    super.initState();
    _loadCover();
  }

  @override
  void didUpdateWidget(BookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.coverUrl != widget.book.coverUrl) _loadCover();
  }

  void _loadCover() {
    final dataUrl = widget.book.coverUrl;
    if (dataUrl == null) {
      _cover = null;
      return;
    }
    _cover = _covers.remove(widget.book) ?? compute(_decodeCover, dataUrl);
    _covers[widget.book] = _cover!;
    if (_covers.length > 32) _covers.remove(_covers.keys.first);
  }

  static Uint8List? _decodeCover(String dataUrl) {
    try {
      return base64.decode(dataUrl.substring(dataUrl.indexOf(',') + 1));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cover == null) return widget.placeholder;
    return FutureBuilder<Uint8List?>(
      future: _cover,
      builder: (context, snapshot) {
        final loading = widget.loading;
        if (snapshot.connectionState != ConnectionState.done) return loading;
        final bytes = snapshot.data;
        if (bytes == null) return widget.placeholder;
        return Image.memory(
          bytes,
          cacheWidth: widget.cacheWidth,
          fit: widget.fit,
          frameBuilder: (_, child, frame, _) => frame == null ? loading : child,
          errorBuilder: (_, _, _) => widget.placeholder,
        );
      },
    );
  }
}

class HighlightBadge extends StatelessWidget {
  const HighlightBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xe60f0e17),
      borderRadius: BorderRadius.circular(6),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.format_paint, size: 13, color: Color(0xfff2a65a)),
        const SizedBox(width: 4),
        Text(
          '$count',
          semanticsLabel: '$count highlights',
          style: const TextStyle(fontSize: 12, color: Color(0xffe8e4f0)),
        ),
      ],
    ),
  );
}
