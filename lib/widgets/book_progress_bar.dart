import 'package:flutter/material.dart';

const completedBookColor = Color(0xFF10B981);

class BookProgressBar extends StatelessWidget {
  const BookProgressBar({
    super.key,
    required this.percentage,
    required this.completed,
  });

  final double percentage;
  final bool completed;

  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    value: completed ? 1 : percentage.clamp(0, 100) / 100,
    color: completed ? completedBookColor : null,
    semanticsLabel: completed ? 'Completado' : 'Progreso de lectura',
    minHeight: 3,
  );
}
