import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/character_map.dart';
import '../services/character_relationships.dart';

const connections = {
  'family': ('Familia', Color(0xffbb9af7)),
  'friendship': ('Amistad', Color(0xff76baff)),
  'romance': ('Amor', Color(0xfff472b6)),
  'conflict': ('Conflicto', Color(0xfff87171)),
  'work': ('Trabajo', Color(0xff34d399)),
  'other': ('Otros', Color(0xffa6a4b9)),
};

class Cast {
  Cast(this.entries) : relations = CharacterRelationships(entries) {
    final idsByName = <String, List<String>>{};
    for (final e in entries) {
      if (e.kind == Discovery.person) {
        names[e.person] = e.description;
        (idsByName[e.description.trim().toLowerCase()] ??= []).add(e.person);
      }
      weight[e.person] = (weight[e.person] ?? 0) + 1;
      if (e.kind == Discovery.relationship) {
        weight[e.target] = (weight[e.target] ?? 0) + 1;
      }
    }
    for (final people in idsByName.values.where((group) => group.length > 1)) {
      for (final (index, id) in people.indexed) {
        names[id] = '${names[id]} · ${index + 1}';
      }
    }
  }
  final CharacterRelationships relations;
  final List<CharacterEntry> entries;
  final names = <String, String>{};
  Map<String, CharacterEntry> get latest => relations.latest;
  final weight = <String, int>{};
  List<CharacterEntry> about(String id) =>
      entries.where((e) => e.person == id || e.target == id).toList();
}

typedef LayoutInput = ({
  List<String> ids,
  List<(String, String)> links,
  Map<String, Offset> pinned,
});

Map<String, Offset> arrangeCast(LayoutInput input) {
  final ids = input.ids;
  final n = ids.length;
  const center = Offset(5000, 5000);
  final points = <String, Offset>{
    for (var i = 0; i < n; i++)
      ids[i]:
          input.pinned[ids[i]] ??
          center + Offset.fromDirection(i * 2.39996, 112 * math.sqrt(i)),
  };
  final iterations = n > 120 ? 24 : 72;
  for (var step = 0; step < iterations; step++) {
    final delta = {for (final id in ids) id: Offset.zero};
    for (var i = 0; i < n; i++) {
      final a = ids[i];
      for (var j = i + 1; j < n; j++) {
        final b = ids[j];
        final diff = points[a]! - points[b]!;
        if (diff.distanceSquared > 250000) continue;
        final d = math.max(1.0, diff.distance);
        final force =
            (d <= 1 ? const Offset(1, 0) : diff / d) *
            (math.max(0.0, 170 - d) * 0.45 + 180000 / (d * d));
        delta[a] = delta[a]! + force;
        delta[b] = delta[b]! - force;
      }
    }
    for (final (a, b) in input.links) {
      final diff = points[a]! - points[b]!;
      final d = math.max(1.0, diff.distance);
      final force = diff / d * ((d - 244) * 0.18);
      delta[a] = delta[a]! - force;
      delta[b] = delta[b]! + force;
    }
    for (final id in ids) {
      if (input.pinned.containsKey(id)) continue;
      final force = delta[id]! + (center - points[id]!) * 0.021;
      final speed = 26 * (1 - step / iterations);
      points[id] =
          points[id]! + force * (speed / math.max(speed, force.distance));
    }
  }
  return points;
}

class CharacterGraph extends StatefulWidget {
  const CharacterGraph({
    super.key,
    required this.cast,
    required this.positions,
    required this.open,
    required this.onMove,
    this.focus,
    this.category,
  });
  final Cast cast;
  final Map<String, Offset> positions;
  final ValueChanged<String> open;
  final void Function(String, Offset)? onMove;
  final String? focus;
  final String? category;
  @override
  State<CharacterGraph> createState() => _CharacterGraphState();
}

class _CharacterGraphState extends State<CharacterGraph> {
  final camera = TransformationController();
  Map<String, Offset> points = {};
  List<CharacterEntry> links = [];
  Size viewport = Size.zero;
  int request = 0;

  @override
  void initState() {
    super.initState();
    _arrange();
  }

  @override
  void didUpdateWidget(CharacterGraph old) {
    super.didUpdateWidget(old);
    if (old.cast.entries != widget.cast.entries ||
        old.focus != widget.focus ||
        old.category != widget.category) {
      _arrange();
    }
  }

  Future<void> _arrange() async {
    final rev = ++request;
    final cast = widget.cast;
    final focus = widget.focus;
    final edges = cast.latest.values
        .where(
          (e) =>
              (widget.category == null || e.category == widget.category) &&
              (focus == null || e.person == focus || e.target == focus),
        )
        .toList();
    final ids = focus == null && widget.category == null
        ? cast.names.keys.toList()
        : {
            ?focus,
            ...edges.map((e) => e.person),
            ...edges.map((e) => e.target),
          }.toList();
    final input = (
      ids: ids,
      links: edges.map((e) => (e.person, e.target)).toList(),
      pinned: Map.of(widget.positions),
    );
    final result = ids.length > 30
        ? await compute(arrangeCast, input)
        : arrangeCast(input);
    if (!mounted || rev != request) return;
    setState(() {
      points = result;
      links = edges;
    });
    _scheduleFit();
  }

  void _scheduleFit() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fit();
    });
  }

  void _fit() {
    if (points.isEmpty || viewport.isEmpty) return;
    final bounds = points.values
        .map((p) => Rect.fromCenter(center: p, width: 188, height: 204))
        .reduce((a, b) => a.expandToInclude(b));
    final scale = math
        .min(viewport.width / bounds.width, viewport.height / bounds.height)
        .clamp(0.05, 1.25);
    final offset = viewport.center(Offset.zero) - bounds.center * scale;
    camera.value = Matrix4.identity()
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _zoom(double ratio) {
    final center = viewport.center(Offset.zero);
    final world = camera.toScene(center);
    final scale = (camera.value.getMaxScaleOnAxis() * ratio).clamp(0.05, 3.0);
    camera.value = Matrix4.identity()
      ..translateByDouble(
        center.dx - world.dx * scale,
        center.dy - world.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  void dispose() {
    camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      if (viewport != constraints.biggest) {
        viewport = constraints.biggest;
        _scheduleFit();
      }
      if (points.isEmpty) {
        return Center(
          child: Text(
            widget.category == null
                ? 'Distribuyendo personajes…'
                : 'No hay vínculos de este tipo.',
          ),
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            constrained: false,
            transformationController: camera,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            minScale: 0.05,
            maxScale: 3,
            child: SizedBox.square(
              dimension: 10000,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(painter: _Edges(points, links)),
                  ),
                  for (final node in points.entries)
                    _node(node.key, node.value),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 12,
            right: 12,
            child: Card(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Acercar',
                    icon: const Icon(Icons.add),
                    onPressed: () => _zoom(1.3),
                  ),
                  IconButton(
                    tooltip: 'Ajustar mapa',
                    icon: const Icon(Icons.fit_screen_outlined),
                    onPressed: _fit,
                  ),
                  IconButton(
                    tooltip: 'Alejar',
                    icon: const Icon(Icons.remove),
                    onPressed: () => _zoom(1 / 1.3),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _node(String id, Offset center) {
    final name = widget.cast.names[id] ?? '';
    final selected = widget.focus == id;
    final radius = 25.0 + math.min(13, widget.cast.weight[id] ?? 1);
    final initials = name
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((w) => w.characters.first)
        .join()
        .toUpperCase();
    const amber = Color(0xfff2a65a);
    return Positioned(
      key: ValueKey(id),
      left: center.dx - 74,
      top: center.dy - radius,
      width: 148,
      child: GestureDetector(
        onTap: () => widget.open(id),
        behavior: HitTestBehavior.opaque,
        onPanUpdate: widget.onMove == null
            ? null
            : (event) {
                final next = points[id]! + event.delta;
                setState(
                  () => points[id] = Offset(
                    next.dx.clamp(80, 9920),
                    next.dy.clamp(80, 9920),
                  ),
                );
              },
        onPanEnd: widget.onMove == null
            ? null
            : (_) => widget.onMove!(id, points[id]!),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Column(
            children: [
              Container(
                width: radius * 2,
                height: radius * 2,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? amber : const Color(0xff252336),
                  border: Border.all(color: amber, width: 2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x33f2a65a), blurRadius: 18),
                  ],
                ),
                child: Text(
                  initials,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.black : amber,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xff1a1827),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Text(
                    name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: Color(0xffe8e4f0),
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

class _Edges extends CustomPainter {
  _Edges(this.points, this.edges);
  final Map<String, Offset> points;
  final List<CharacterEntry> edges;
  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final a = points[e.person]!, b = points[e.target]!;
      final color = connections[e.category]?.$2 ?? Colors.grey;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.6;
      canvas.drawLine(a, b, paint);
      final v = b - a;
      if (v.distance < 145) continue;
      final dir = v / v.distance;
      final tip = b - dir * 43;
      canvas.drawLine(
        tip,
        tip - Offset.fromDirection(dir.direction + .5, 10),
        paint,
      );
      canvas.drawLine(
        tip,
        tip - Offset.fromDirection(dir.direction - .5, 10),
        paint,
      );
      final label = TextPainter(
        text: TextSpan(
          text: e.description,
          style: TextStyle(
            fontSize: 12,
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 112);
      final mid = (a + b) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: mid, width: label.width + 16, height: 26),
          const Radius.circular(12),
        ),
        Paint()..color = const Color(0xff252336),
      );
      label.paint(canvas, mid - Offset(label.width / 2, label.height / 2));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_Edges old) => true;
}
