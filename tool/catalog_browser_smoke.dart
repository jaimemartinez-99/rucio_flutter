import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rucio_flutter/screens/catalog_browser.dart';
import 'package:webview_windows/webview_windows.dart';

T? findWidget<T extends Widget>() {
  T? match;
  void visit(Element element) {
    if (element.widget is T) match = element.widget as T;
    element.visitChildren(visit);
  }

  visit(WidgetsBinding.instance.rootElement!);
  return match;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final log = File('catalog-browser.log');
  void report(String value) =>
      log.writeAsStringSync('$value\n', mode: FileMode.append, flush: true);
  report('start');
  runApp(
    ProviderScope(
      child: MaterialApp(
        home: CatalogBrowser(
          search: Uri.https('annas-archive.gd', '/search', {
            'q': 'Quijote',
            'ext': 'epub',
          }),
        ),
      ),
    ),
  );
  try {
    await Future<void>.delayed(const Duration(seconds: 10));
    final controller = findWidget<Webview>()!.controller;
    final count = await controller.executeScript(
      """document.querySelectorAll('a[href^="/md5/"]').length""",
    );
    report(
      'Anna links=$count, connection error=${findWidget<ColoredBox>()?.child is Center}',
    );
    await controller.loadUrl('https://www.gutenberg.org/ebooks/2000');
    await Future<void>.delayed(const Duration(seconds: 6));
    final title = await controller.executeScript(
      'document.title.includes("Quijote")',
    );
    report('Quijote page=$title');
    if (const bool.fromEnvironment('TEST_EPUB_DOWNLOAD')) {
      await controller.loadUrl(
        'https://www.gutenberg.org/cache/epub/2000/pg2000-images-3.epub',
      );
      for (int i = 0; i < 30 && findWidget<AlertDialog>() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      report('download prompt=${findWidget<AlertDialog>() != null}');
    }
    runApp(const SizedBox.shrink());
    await Future<void>.delayed(const Duration(seconds: 1));
    report('closed');
    exit(0);
  } catch (error) {
    report('failure ${error.runtimeType}');
    exit(1);
  }
}
