import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/book.dart';
import 'rucio_loading.dart';

class BookCard extends StatefulWidget {
  final Book book;
  final double progress;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const BookCard({
    super.key,
    required this.book,
    this.progress = 0,
    this.onTap,
    this.onLongPress,
  });

  @override
  State<BookCard> createState() => _BookCardState();
}

class _BookCardState extends State<BookCard> {
  static final _covers = <Book, Future<Uint8List?>>{};
  Future<Uint8List?>? _cover;

  @override
  void initState() {
    super.initState();
    _loadCover();
  }

  @override
  void didUpdateWidget(BookCard oldWidget) {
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
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap ?? () => context.go('/reader/${widget.book.id}'),
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _cover != null
                  ? Container(
                      color: const Color(0xFF252336),
                      padding: const EdgeInsets.all(6),
                      child: FutureBuilder<Uint8List?>(
                        future: _cover,
                        builder: (context, snapshot) {
                          const loading = RucioLoading(size: 60);
                          if (snapshot.connectionState != ConnectionState.done) {
                            return loading;
                          }
                          final bytes = snapshot.data;
                          if (bytes == null) return _placeholder(context);
                          return Image.memory(
                            bytes,
                            cacheWidth: 480,
                            fit: BoxFit.contain,
                            frameBuilder: (_, child, frame, _) =>
                                frame == null ? loading : child,
                            errorBuilder: (context, error, stackTrace) =>
                                _placeholder(context),
                          );
                        },
                      ),
                    )
                  : _placeholder(context),
            ),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (widget.book.author != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.book.author!,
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
                      value: widget.progress.clamp(0, 100) / 100,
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
