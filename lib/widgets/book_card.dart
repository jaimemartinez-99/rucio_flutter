import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture, compute;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/book.dart';
import 'book_progress_bar.dart';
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
        onSecondaryTap: onLongPress,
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
                    child: BookProgressBar(
                      percentage: progress,
                      completed: book.isCompleted,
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

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    required this.placeholder,
    this.fit = BoxFit.contain,
    this.cacheWidth = 480,
    this.onFrame,
    this.loading = const RucioLoading(size: 48),
  });

  final Book book;
  final Widget placeholder;
  final BoxFit fit;
  final int cacheWidth;
  final VoidCallback? onFrame;
  final Widget loading;

  @override
  Widget build(BuildContext context) {
    final url = book.coverUrl;
    if (url == null || url.isEmpty) return placeholder;
    return Image(
      image: ResizeImage(_CoverImage(book.id, url), width: cacheWidth),
      fit: fit,
      filterQuality: FilterQuality.low,
      frameBuilder: (_, child, frame, synchronous) {
        if (frame == null) return loading;
        if (!synchronous) onFrame?.call();
        return child;
      },
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

class _CoverImage extends ImageProvider<_CoverImage> {
  const _CoverImage(this.id, this.url);
  final String id;
  final String url;

  static final _slots = Queue.of(List.generate(3, (_) => Future<void>.value()));

  @override
  Future<_CoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _CoverImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: key._load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final free = _slots.removeFirst();
    final done = Completer<void>();
    _slots.addLast(done.future);
    await free;
    try {
      final bytes = await compute(_decodeCover, url);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } finally {
      done.complete();
    }
  }

  static Uint8List _decodeCover(String dataUrl) =>
      base64.decode(dataUrl.substring(dataUrl.indexOf(',') + 1));

  @override
  bool operator ==(Object other) =>
      other is _CoverImage && other.id == id && other.url == url;

  @override
  int get hashCode => id.hashCode;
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
