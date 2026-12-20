import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rucio_flutter/models/book.dart';
import 'package:rucio_flutter/widgets/bookshelf.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final output = File('bookshelf-benchmark.log');
  output.writeAsStringSync('');
  void report(String text) =>
      output.writeAsStringSync('$text\n', mode: FileMode.append, flush: true);
  FlutterError.onError = (error) {
    report(error.toString());
    exit(1);
  };
  final frames = <ui.FrameTiming>[];
  binding.addTimingsCallback(frames.addAll);
  final controller = ScrollController();
  final key = GlobalKey();
  final asset = await rootBundle.load('assets/icon/icon.png');
  final codec = await ui.instantiateImageCodec(
    asset.buffer.asUint8List(),
    targetWidth: 384,
  );
  final image = (await codec.getNextFrame()).image;
  final encoded = await image.toByteData(format: ui.ImageByteFormat.png);
  final cover = base64Encode(encoded!.buffer.asUint8List());
  image.dispose();
  codec.dispose();
  final books = List.generate(
    180,
    (i) => Book(
      id: '$i',
      userId: 'fixture',
      title: 'El libro de las historias $i',
      author: 'Autor $i',
      createdAt: DateTime(2026),
      coverUrl: 'data:image/png;id=$i;base64,$cover',
    ),
  );
  report('books=${books.length} coverBytes=${encoded.lengthInBytes}');
  Future<void> measure(String name, Future<void> Function() task) async {
    frames.clear();
    final timer = Stopwatch()..start();
    await task();
    timer.stop();
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (frames.isEmpty) throw StateError('No timings for $name');
    final build = frames.map((f) => f.buildDuration.inMicroseconds).toList()
      ..sort();
    final raster = frames.map((f) => f.rasterDuration.inMicroseconds).toList()
      ..sort();
    final slow = frames
        .where(
          (f) =>
              f.buildDuration.inMicroseconds > 16667 ||
              f.rasterDuration.inMicroseconds > 16667,
        )
        .length;
    final p95 = (frames.length * .95).ceil() - 1;
    report(
      '$name elapsedMs=${timer.elapsedMilliseconds} frames=${frames.length} slow=$slow '
      'buildP95us=${build[p95]} rasterP95us=${raster[p95]} '
      'buildMaxUs=${build.last} rasterMaxUs=${raster.last} rssMB=${ProcessInfo.currentRss ~/ 1048576}',
    );
  }

  await measure('open', () async {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SizedBox.expand(
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                key: key,
                width: 2500,
                height: 900,
                child: Bookshelf(
                  books: books,
                  controller: controller,
                  onManage: (_) {},
                  counts: null,
                  progress: {for (final b in books) b.id: 50},
                  pages: {
                    for (final b in books)
                      b.id: 50 + int.parse(b.id) * 67 % 600,
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await binding.endOfFrame;
  });
  final box = key.currentContext!.findRenderObject()! as RenderBox;
  binding.handlePointerEvent(
    const PointerAddedEvent(kind: PointerDeviceKind.mouse, device: 777),
  );
  Future<void> sweep() async {
    for (var i = 0; i <= 160; i++) {
      binding.handlePointerEvent(
        PointerHoverEvent(
          kind: PointerDeviceKind.mouse,
          device: 777,
          position: box.localToGlobal(Offset(40 + i * 15, 188)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    binding.handlePointerEvent(
      const PointerHoverEvent(kind: PointerDeviceKind.mouse, device: 777),
    );
  }

  await measure('hover', sweep);
  await measure('repeat', sweep);
  await measure('scroll', () async {
    for (final offset in [controller.position.maxScrollExtent, 0.0]) {
      await controller.animateTo(
        offset,
        duration: const Duration(milliseconds: 1250),
        curve: Curves.linear,
      );
    }
  });
  exit(0);
}
