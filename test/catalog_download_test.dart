import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/services/catalog_download.dart';

void main() {
  test('Direct imports accept HTTPS without credentials', () {
    expect(
      CatalogDownload.supported(
        Uri.parse('https://books.example/file.epub?key=abc'),
      ),
      isTrue,
    );
    for (final url in [
      'http://books.example/file.epub',
      'file:///file.epub',
      'https://user@books.example',
      'https://127.0.0.1/file.epub',
      'https://books.example:9443',
    ]) {
      expect(CatalogDownload.supported(Uri.parse(url)), isFalse, reason: url);
    }
  });

  test(
    'Progress includes all chunks and rejects oversized and incomplete responses',
    () async {
      Stream<List<int>> data() => Stream.fromIterable([
        [80, 75],
        [3, 4],
      ]);
      final progress = <double?>[];
      expect(await CatalogDownload.collect(data(), 4, progress.add), [
        80,
        75,
        3,
        4,
      ]);
      expect(progress, [0.5, 1.0]);
      for (final size in [5, CatalogDownload.limit + 1]) {
        await expectLater(
          CatalogDownload.collect(data(), size, (_) {}),
          throwsFormatException,
        );
      }
      await expectLater(
        CatalogDownload.collect(Stream.value('<html>'.codeUnits), -1, (_) {}),
        throwsFormatException,
      );
    },
  );

  test(
    'Newly completed EPUBs can be offered without reading other downloads',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'rucio-arrivals-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final temp = File('${directory.path}/book.crdownload');
      final previous = File('${directory.path}/previous.epub');
      await previous.create();
      final result = CatalogDownload.arrivals(
        directory,
      ).first.timeout(const Duration(seconds: 6));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await temp.create();
      await previous.writeAsString('changed');
      final completed = await temp.rename('${directory.path}/book.EPUB');
      expect((await result).uri, completed.uri);
    },
  );
}
