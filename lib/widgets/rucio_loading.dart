import 'package:flutter/material.dart';

class RucioLoading extends StatelessWidget {
  const RucioLoading({super.key, this.size = 88});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        label: 'Cargando',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColorFiltered(
              colorFilter: const ColorFilter.matrix([
                0,
                0,
                0,
                0,
                233,
                0,
                0,
                0,
                0,
                120,
                0,
                0,
                0,
                0,
                23,
                1.4,
                0,
                0,
                0,
                -70,
              ]),
              child: Image.asset(
                'assets/icon/icon.png',
                width: size,
                height: size,
                cacheWidth: 256,
                excludeFromSemantics: true,
              ),
            ),
            if (size >= 80)
              SizedBox(
                width: size * .65,
                child: const LinearProgressIndicator(
                  minHeight: 2,
                  color: Color(0xFFF2A65A),
                  backgroundColor: Color(0xFF252336),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
