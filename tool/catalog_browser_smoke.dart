import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rucio_flutter/screens/catalog_browser.dart';
import 'package:rucio_flutter/services/archive_search.dart';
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
  const zLibrary = bool.fromEnvironment('TEST_Z_LIBRARY');
  runApp(
    ProviderScope(
      child: MaterialApp(
        home: CatalogBrowser(
          search: zLibrary
              ? ArchiveSearch.zLibrary('Don Quijote', spanish: true)
              : Uri.https('annas-archive.gd', '/search', {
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
    if (zLibrary) {
      for (var attempt = 0; attempt < 4; attempt++) {
        final count = await controller.executeScript(
          """document.querySelectorAll('a[href*="/book/"],z-bookcard').length""",
        );
        final waiting = await controller.executeScript(
          """document.title.toLowerCase().includes("checking your browser")""",
        );
        report('Z-Library results=$count verification=$waiting');
        if (count is num && count > 0) {
          final book = await controller.executeScript(r"""
            (() => {
              const items = Array.from(document.querySelectorAll('z-bookcard,a[href*="/book/"]'));
              let match = null;
              let cervantes = null;
              for (const item of items) {
                const text = item.textContent;
                const href = item.getAttribute('href') || item.getAttribute('booklink');
                if (!href || !/quijote/i.test(text)) continue;
                const url = new URL(href, location.href);
                if (url.origin !== location.origin || !url.pathname.startsWith('/book/')) continue;
                if (/cervantes/i.test(text)) {
                  const year = Number(item.getAttribute('year'));
                  if (year > 0 && year < 1900) return url.pathname;
                  cervantes ??= url.pathname;
                }
                match ??= url.pathname;
              }
              return cervantes ?? match;
            })()
          """);
          final summary = await controller.executeScript(r"""
            (() => ({
              host:location.hostname,
              titleMatches:/quijote/i.test(document.title),
              cards:document.querySelectorAll('z-bookcard').length,
              matching:[...document.querySelectorAll('z-bookcard')].filter(el=>/quijote/i.test(el.textContent)).length,
              epub:document.querySelectorAll('z-bookcard[extension="epub" i]').length,
              spanish:document.querySelectorAll('z-bookcard[language="spanish" i]').length
            }))()
          """);
          report('Quijote record=${book != null}, page=$summary');
          if (book is String && book.startsWith('/book/')) {
            await controller.executeScript(
              'location.assign(${jsonEncode(book)})',
            );
            await Future<void>.delayed(const Duration(seconds: 6));
            final detail = await controller.executeScript(r"""
              (() => ({
                title: /quijote/i.test(document.title),
                detail: location.pathname.startsWith('/book/'),
                epub: /epub/i.test(document.body.innerText),
                downloadLink: !!document.querySelector('a[href^="/dl/"]'),
                login: /log in|sign in|iniciar sesi[oó]n/i.test(document.body.innerText)
              }))()
            """);
            report('Public record=$detail');
            if (const bool.fromEnvironment('TEST_PUBLIC_EPUB')) {
              final started = await controller.executeScript("""
                (() => {
                  const link = document.querySelector('a[href^="/dl/"]');
                  const text = document.body.innerText;
                  if (!link || location.host !== '${ArchiveSearch.zLibraryHost}' ||
                      !/quijote/i.test(document.title) || !/cervantes/i.test(text) ||
                      !/epub/i.test(text) || !link.getClientRects().length ||
                      !/log in|sign in|iniciar sesi[oó]n/i.test(text)) return false;
                  link.click();
                  return true;
                })()
              """);
              if (started == true) {
                for (
                  int i = 0;
                  i < 30 && findWidget<AlertDialog>() == null;
                  i++
                ) {
                  await Future<void>.delayed(const Duration(milliseconds: 500));
                }
              }
              report(
                'Public EPUB clicked=$started prompt=${findWidget<AlertDialog>() != null}',
              );
            }
          }
          break;
        }
        if (attempt < 3) await Future<void>.delayed(const Duration(seconds: 5));
      }
    } else {
      final count = await controller.executeScript(
        """document.querySelectorAll('a[href^="/md5/"]').length""",
      );
      report(
        'Anna links=$count, connection error=${findWidget<ColoredBox>()?.child is Center}',
      );
    }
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
