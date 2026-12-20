import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/book.dart';
import 'book_card.dart';
import 'book_progress_bar.dart';

class Bookshelf extends StatelessWidget {
  const Bookshelf({
    super.key,
    required this.books,
    required this.pages,
    required this.progress,
    required this.counts,
    required this.controller,
    required this.onManage,
  });

  final List<Book> books;
  final Map<String, int> pages;
  final Map<String, double> progress;
  final Map<String, int>? counts;
  final ScrollController controller;
  final ValueChanged<Book> onManage;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        double snap(double value) => (value * dpr).round() / dpr;
        final available = math.max(1.0, constraints.maxWidth - 40);
        final rows = <List<_Volume>>[];
        var remaining = 0.0;
        for (final book in books) {
          final count = pages[book.id] ?? 0;
          final scale = count > 0 ? count / (count + 360) : .45;
          final spine = snap(47 + scale * 44);
          if (remaining < spine || rows.isEmpty) {
            rows.add([]);
            remaining = available;
          }
          final height = snap(172 + 85 * scale);
          final width = math.min(available, spine);
          rows.last.add(_Volume(book, width, height));
          remaining -= width;
        }
        return ListView.builder(
          controller: controller,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 88),
          itemExtent: 295,
          itemCount: rows.length,
          itemBuilder: (context, index) => CustomPaint(
            painter: _WoodShelf(index),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 29),
              child: _ShelfRow(
                volumes: rows[index],
                progress: progress,
                counts: counts,
                pages: pages,
                onManage: onManage,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Volume {
  const _Volume(this.book, this.width, this.height);
  final Book book;
  final double width;
  final double height;
}

class _ShelfRow extends StatefulWidget {
  const _ShelfRow({
    required this.volumes,
    required this.progress,
    required this.counts,
    required this.pages,
    required this.onManage,
  });

  final List<_Volume> volumes;
  final Map<String, double> progress;
  final Map<String, int>? counts;
  final Map<String, int> pages;
  final ValueChanged<Book> onManage;

  @override
  State<_ShelfRow> createState() => _ShelfRowState();
}

class _ShelfRowState extends State<_ShelfRow>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 185),
  )..addListener(_tick);
  String? _hovered;
  final _turns = <String, ValueNotifier<double>>{};
  Map<String, double> _from = {};

  void _tick() {
    final t = Curves.easeOutCubic.transform(_animation.value);
    for (final entry in _from.entries) {
      final target = entry.key == _hovered ? 1.0 : 0.0;
      final value = entry.value + (target - entry.value) * t;
      _turns[entry.key]?.value = value < .002 ? 0 : value;
    }
  }

  void _hover(String id, bool inside) {
    if (!inside && _hovered != id) return;
    _hovered = inside ? id : null;
    _from = {
      for (final entry in _turns.entries)
        if (entry.value.value > 0 || entry.key == _hovered)
          entry.key: entry.value.value,
    };
    _animation.forward(from: 0);
  }

  @override
  void didUpdateWidget(_ShelfRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.volumes.map((v) => v.book.id).toSet();
    _turns.removeWhere((id, turn) {
      if (ids.contains(id)) return false;
      turn.dispose();
      return true;
    });
    if (!ids.contains(_hovered)) _hovered = null;
  }

  @override
  void dispose() {
    _animation.dispose();
    for (final turn in _turns.values) {
      turn.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final turns = [
      for (final v in widget.volumes)
        _turns.putIfAbsent(v.book.id, () => ValueNotifier(0.0)),
    ];
    return Flow(
      delegate: _ShelfLayout(widget.volumes, turns, _animation),
      children: [
        for (final (i, volume) in widget.volumes.indexed)
          _ShelfBook(
            key: ValueKey(volume.book.id),
            volume: volume,
            turn: turns[i],
            pages: widget.pages[volume.book.id] ?? 0,
            progress: widget.progress[volume.book.id] ?? 0,
            count: widget.counts == null
                ? null
                : widget.counts![volume.book.id] ?? 0,
            onManage: () => widget.onManage(volume.book),
            onHover: (inside) => _hover(volume.book.id, inside),
          ),
      ],
    );
  }
}

class _ShelfLayout extends FlowDelegate {
  _ShelfLayout(this.volumes, this.turns, Animation<double> animation)
    : total = volumes.fold<double>(0, (sum, v) => sum + v.width),
      super(repaint: animation);

  final List<_Volume> volumes;
  final List<ValueNotifier<double>> turns;
  final double total;
  static const extra = 80.0;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(
        width: volumes[i].width + extra,
        height: volumes[i].height,
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    final expansion = turns.fold<double>(
      0,
      (sum, turn) => sum + turn.value * extra,
    );
    final scale = math.min(1.0, (context.size.width - expansion) / total);
    var x = 0.0;
    for (var i = 0; i < volumes.length; i++) {
      final volume = volumes[i];
      final width = volume.width * scale + extra * turns[i].value;
      context.paintChild(
        i,
        transform: Matrix4.translationValues(
          x,
          context.size.height - volume.height,
          0,
        )..scaleByDouble(width / (volume.width + extra), 1, 1, 1),
      );
      x += width;
    }
  }

  @override
  bool shouldRelayout(_ShelfLayout oldDelegate) =>
      volumes != oldDelegate.volumes;

  @override
  bool shouldRepaint(_ShelfLayout oldDelegate) => true;
}

class _ShelfBook extends StatelessWidget {
  const _ShelfBook({
    super.key,
    required this.volume,
    required this.turn,
    required this.pages,
    required this.progress,
    required this.count,
    required this.onManage,
    required this.onHover,
  });

  final _Volume volume;
  final ValueNotifier<double> turn;
  final int pages;
  final double progress;
  final int? count;
  final VoidCallback onManage;
  final ValueChanged<bool> onHover;

  static const _cloth = [
    Color(0xff823448),
    Color(0xff21605e),
    Color(0xff945135),
    Color(0xff354c76),
    Color(0xff6a4671),
    Color(0xff4b6242),
    Color(0xff854038),
    Color(0xff28546b),
    Color(0xff86602d),
  ];

  @override
  Widget build(BuildContext context) {
    final book = volume.book;
    final color = _cloth[book.id.hashCode % _cloth.length];
    final label = [
      book.title,
      ?book.author,
      if (pages > 0) '≈ $pages págs.',
      if (count != null) '$count highlights',
      if (book.isCompleted)
        'Completado, 100 % leído'
      else if (progress > 0)
        '${progress.round()} % leído',
    ].join(' · ');
    final expanded = volume.width + _ShelfLayout.extra;
    final spineWidth = math.max(1.0, volume.width - 2);
    final fullWidth = expanded * spineWidth / volume.width;
    final front = RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: ColoredBox(
          color: color,
          child: CustomPaint(
            foregroundPainter: const _Binding(true, 0),
            child: Stack(
              fit: StackFit.expand,
              children: [
                BookCover(
                  book: book,
                  cacheWidth: 256,
                  placeholder: CustomPaint(
                    painter: const _CoverFrame(),
                    child: _Lettering(book: book, face: true),
                  ),
                ),
                if (book.isCompleted)
                  const Positioned(
                    left: 4,
                    right: 4,
                    bottom: 4,
                    height: 3,
                    child: ColoredBox(color: completedBookColor),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: label,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => context.go('/reader/${book.id}'),
          onLongPress: onManage,
          onSecondaryTap: onManage,
          onHover: onHover,
          hoverColor: Colors.transparent,
          child: ExcludeSemantics(
            child: Padding(
              padding: EdgeInsets.only(right: expanded - fullWidth),
              child: ValueListenableBuilder<double>(
                valueListenable: turn,
                child: SizedBox(
                  width: spineWidth,
                  height: volume.height,
                  child: _Spine(
                    book: book,
                    color: color,
                    progress: progress,
                    count: count,
                  ),
                ),
                builder: (context, amount, spine) => Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: fullWidth * (1 - amount),
                      child: FittedBox(fit: BoxFit.fill, child: spine),
                    ),
                    if (amount > 0)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        width: fullWidth * amount,
                        child: FittedBox(
                          fit: BoxFit.fill,
                          child: SizedBox(
                            width: fullWidth,
                            height: volume.height,
                            child: front,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Spine extends StatefulWidget {
  const _Spine({
    required this.book,
    required this.color,
    required this.progress,
    required this.count,
  });
  final Book book;
  final Color color;
  final double progress;
  final int? count;

  @override
  State<_Spine> createState() => _SpineState();
}

class _SpineState extends State<_Spine> {
  final _snapshot = SnapshotController(allowSnapshotting: true);
  static final _soften = ImageFilter.blur(sigmaX: 1.4, sigmaY: 1.4);
  bool _hasTexture = false;

  void _textureReady() {
    if (_hasTexture) return;
    _hasTexture = true;
    _snapshot.clear();
  }

  @override
  void didUpdateWidget(_Spine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.book.coverUrl != oldWidget.book.coverUrl) {
      _hasTexture = false;
      _snapshot.clear();
    } else if (widget.book.title != oldWidget.book.title ||
        widget.book.author != oldWidget.book.author ||
        widget.book.isCompleted != oldWidget.book.isCompleted ||
        widget.progress != oldWidget.progress ||
        widget.count != oldWidget.count) {
      _snapshot.clear();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _snapshot.clear();
  }

  @override
  void dispose() {
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MediaQuery.textScalerOf(context);
    MediaQuery.devicePixelRatioOf(context);
    final book = widget.book;
    return SnapshotWidget(
      controller: _snapshot,
      autoresize: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: ColoredBox(
          color: widget.color,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (book.coverUrl != null)
                DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x24090810),
                        Color(0xa8090810),
                        Color(0xa8090810),
                        Color(0x24090810),
                      ],
                      stops: [0, .21, .79, 1],
                    ),
                  ),
                  child: ImageFiltered(
                    imageFilter: _soften,
                    child: BookCover(
                      book: book,
                      fit: BoxFit.cover,
                      cacheWidth: 256,
                      onFrame: _textureReady,
                      loading: const SizedBox.shrink(),
                      placeholder: const SizedBox.shrink(),
                    ),
                  ),
                ),
              CustomPaint(painter: _Binding(false, book.id.hashCode % 3)),
              _Lettering(book: book, face: false),
              if (widget.count case final count?)
                Positioned(
                  bottom: 10,
                  left: 3,
                  right: 3,
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: HighlightBadge(count: count),
                    ),
                  ),
                ),
              if (book.isCompleted || widget.progress > 0)
                Positioned(
                  left: 4,
                  right: 4,
                  bottom: 4,
                  height: 3,
                  child: ColoredBox(
                    color: Colors.black45,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: book.isCompleted
                          ? 1
                          : widget.progress.clamp(0, 100) / 100,
                      child: ColoredBox(
                        color: book.isCompleted
                            ? completedBookColor
                            : const Color(0xffffc276),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Lettering extends StatelessWidget {
  const _Lettering({required this.book, required this.face});
  final Book book;
  final bool face;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        face ? 20 : 5,
        face ? 38 : 28,
        face ? 15 : 5,
        39,
      ),
      child: RotatedBox(
        quarterTurns: face ? 0 : 3,
        child: LayoutBuilder(
          builder: (context, constraints) => FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: math.max(face ? 124.0 : 132.0, constraints.maxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    book.title,
                    maxLines: face ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      fontFamilyFallback: const ['serif'],
                      fontWeight: FontWeight.w600,
                      fontSize: face ? 18 : 15,
                      height: 1.1,
                      color: const Color(0xffffedc6),
                      shadows: const [
                        Shadow(offset: Offset(0, 1), color: Colors.black87),
                      ],
                    ),
                  ),
                  if (book.author case final author?) ...[
                    SizedBox(height: face ? 10 : 4),
                    Text(
                      author,
                      maxLines: face ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.1,
                        letterSpacing: .35,
                        color: Color(0xfff5dab0),
                        shadows: [
                          Shadow(offset: Offset(0, 1), color: Colors.black87),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CoverFrame extends CustomPainter {
  const _CoverFrame();

  @override
  void paint(Canvas canvas, Size size) {
    final gold = Paint()
      ..color = const Color(0xcedbb573)
      ..style = PaintingStyle.stroke;
    final frame = Rect.fromLTRB(13, 9, size.width - 8, size.height - 9);
    canvas.drawRect(frame, gold);
    canvas.drawRect(frame.deflate(3), gold..strokeWidth = .5);
    for (final corner in [
      frame.topLeft,
      frame.topRight,
      frame.bottomLeft,
      frame.bottomRight,
    ]) {
      canvas.drawCircle(corner, 3.5, gold..style = PaintingStyle.fill);
    }
    canvas.translate(frame.center.dx, 25);
    for (var i = 0; i < 8; i++) {
      canvas.rotate(math.pi / 4);
      canvas.drawOval(const Rect.fromLTWH(-1.5, 1, 3, 7), gold);
    }
  }

  @override
  bool shouldRepaint(_CoverFrame old) => false;
}

class _Binding extends CustomPainter {
  const _Binding(this.face, this.pattern);
  final bool face;

  final int pattern;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final width = size.width;
    final height = size.height;
    final paint = Paint();
    final gold = Paint()..color = const Color(0xffdbb573);
    if (!face) {
      for (final y in [10.0, height - 35]) {
        canvas.drawRect(
          Rect.fromLTWH(1, y, width - 2, pattern == 1 ? 3 : 1.3),
          gold,
        );
        canvas.drawRect(Rect.fromLTWH(1, y + 5, width - 2, .8), gold);
      }
      canvas.save();
      canvas.translate(width / 2, 16);
      if (pattern == 0) {
        canvas.rotate(math.pi / 4);
        canvas.drawRect(const Rect.fromLTWH(-4, -4, 8, 8), gold);
      } else if (pattern == 2) {
        for (final x in [-7.0, 0.0, 7.0]) {
          canvas.drawCircle(Offset(x, 0), x == 0 ? 3.5 : 2, gold);
        }
      }
      canvas.restore();
    }
    final sheen = face
        ? const LinearGradient(
            colors: [
              Colors.black54,
              Colors.white30,
              Colors.black38,
              Colors.transparent,
              Colors.transparent,
              Colors.black54,
            ],
            stops: [0, .025, .055, .08, .975, 1],
          )
        : const LinearGradient(
            colors: [
              Colors.black87,
              Colors.white24,
              Colors.white10,
              Colors.transparent,
              Colors.black26,
              Colors.black87,
            ],
            stops: [0, .09, .24, .52, .9, 1],
          );
    canvas.drawRect(rect, paint..shader = sheen.createShader(rect));
    const edges = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.white38,
        Colors.transparent,
        Colors.transparent,
        Colors.black45,
      ],
      stops: [0, .025, .89, 1],
    );
    canvas.drawRect(rect, paint..shader = edges.createShader(rect));
  }

  @override
  bool shouldRepaint(_Binding old) =>
      face != old.face || pattern != old.pattern;
}

class _WoodShelf extends CustomPainter {
  const _WoodShelf(this.index);
  final int index;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final h = size.height;
    final paint = Paint();
    final back = Offset.zero & size;
    const glow = RadialGradient(
      center: Alignment(0, -.5),
      radius: 1.65,
      colors: [Color(0xff573525), Color(0xff2e1d1d), Color(0xff140f15)],
    );
    canvas.drawRect(back, paint..shader = glow.createShader(back));
    final top = Rect.fromLTWH(0, h - 43, width, 23);
    final front = Rect.fromLTWH(0, h - 20, width, 20);
    const depth = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xff2e1711), Color(0xff834d30), Color(0xffbd8053)],
    );
    const lip = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xffeaaf74),
        Color(0xff915734),
        Color(0xff62351e),
        Color(0xff3f2019),
        Color(0xff815036),
        Color(0xff321c18),
      ],
      stops: [0, .10, .46, .74, .84, 1],
    );
    canvas.drawRect(top, paint..shader = depth.createShader(top));
    canvas.drawRect(front, paint..shader = lip.createShader(front));
    final random = math.Random(index);
    paint
      ..shader = null
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 18; i++) {
      final y = h - random.nextDouble() * 42;
      final x = random.nextDouble() * (width + 160) - 160;
      final length = 40 + random.nextDouble() * width / 2;
      final grain = Path()
        ..moveTo(x, y)
        ..quadraticBezierTo(
          x + length * .4,
          y + random.nextDouble() * 5 - 2,
          x + length,
          y,
        );
      paint.color = i.isEven
          ? const Color(0x26643518)
          : const Color(0x1afed0a4);
      canvas.drawPath(grain, paint);
    }
    final shadow = Rect.fromLTWH(0, 0, width, 52);
    const shade = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.black54, Colors.transparent],
    );
    canvas.drawRect(
      shadow,
      paint
        ..style = PaintingStyle.fill
        ..shader = shade.createShader(shadow),
    );
  }

  @override
  bool shouldRepaint(_WoodShelf old) => index != old.index;
}
