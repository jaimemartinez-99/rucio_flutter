import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rucio_flutter/models/book.dart';
import 'package:rucio_flutter/models/highlight.dart';
import 'package:rucio_flutter/widgets/book_progress_bar.dart';
import 'package:rucio_flutter/models/claude_reading_context.dart';
import 'package:rucio_flutter/providers/claude_provider.dart';
import 'package:rucio_flutter/providers/highlights_provider.dart';
import 'package:rucio_flutter/providers/notes_provider.dart';
import 'package:rucio_flutter/providers/progress_provider.dart';
import 'package:rucio_flutter/screens/reader_screen.dart';
import 'package:rucio_flutter/services/reader_content_loader.dart';
import 'package:rucio_flutter/services/reader_webview.dart';
import 'package:rucio_flutter/widgets/claude_chat_sheet.dart';
import 'package:rucio_flutter/models/claude_mode.dart';
import 'package:rucio_flutter/services/claude_service.dart';
import 'support/fake_claude_service.dart';
import 'package:rucio_flutter/services/character_map_repository.dart';
import 'character_map_provider_test.dart' show MemoryStore, sample;

class FakeReaderWebView implements ReaderWebView {
  final events = StreamController<ReaderWebMessage>.broadcast(sync: true);
  final failures = StreamController<String>.broadcast(sync: true);
  final scripts = <String>[];
  bool disposed = false;
  String? loadedHtml;
  int builds = 0;
  Map<String, dynamic>? claudeContext;
  String? claudeError;

  @override
  Stream<ReaderWebMessage> get messages => events.stream;

  @override
  Stream<String> get errors => failures.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> loadHtml(String html) async {
    loadedHtml = html;
    events.add(const ReaderWebMessage('ReaderReady', ''));
  }

  @override
  Future<void> runJavaScript(String script) async {
    scripts.add(script);
    final request = RegExp(r'^requestClaudeContext\((\d+),').firstMatch(script);
    if (request != null && (claudeContext != null || claudeError != null)) {
      events.add(
        ReaderWebMessage(
          'ClaudeContext',
          jsonEncode({
            'requestId': int.parse(request.group(1)!),
            if (claudeError != null)
              'error': claudeError
            else
              'context': script.contains('"quote"')
                  ? {'ranges': List.generate(4, (i) => 'epubcfi($i)')}
                  : claudeContext,
          }),
        ),
      );
    }
  }

  @override
  Widget buildView() {
    builds++;
    return const SizedBox.expand(key: Key('reader-webview'));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await events.close();
    await failures.close();
  }

  void select(
    String action, {
    String text = 'A passage',
    String cfi = 'epubcfi(/6/2!/4/2:0,/1:0,/1:9)',
  }) {
    events.add(
      ReaderWebMessage(
        'SelectionAction',
        jsonEncode({'action': action, 'text': text, 'cfiRange': cfi}),
      ),
    );
  }
}

class FakeContentLoader implements ReaderContentLoader {
  FakeContentLoader(this.completed);
  final bool completed;

  @override
  Future<ReaderContent> load(String bookId) async => ReaderContent(
    html: '<script>var startup = {};</script>',
    book: completed
        ? Book(
            id: bookId,
            userId: 'user',
            title: 'Libro',
            createdAt: DateTime(2026),
            isCompleted: true,
          )
        : null,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RecordingHighlights extends HighlightsNotifier {
  RecordingHighlights(super.ref) : super(bookId: 'book');

  final saved = <({String cfi, String text, String color})>[];
  bool failSave = false;

  @override
  Future<void> fetchHighlights() async {}

  @override
  Future<void> addHighlight(
    String cfiRange,
    String text, {
    String color = '#ffff00',
    String? note,
  }) async {
    if (failSave) throw StateError('Network unavailable');
    saved.add((cfi: cfiRange, text: text, color: color));
  }
}

class FakeNotes extends NotesNotifier {
  FakeNotes(super.ref) : super(bookId: 'book');

  @override
  Future<void> fetchNotes({bool includeBooks = false}) async {}
}

class FakeProgress extends ProgressNotifier {
  FakeProgress(Ref ref) : super(ref, 'book');

  @override
  String get lastCfi => 'saved';

  @override
  double get percentage => 43;

  @override
  void saveProgress(String cfi, double pct) {}

  @override
  Future<void> fetchProgress() async {}

  @override
  Future<void> flushProgress() async {}
}

class RecordingClaude extends ClaudeNotifier {
  RecordingClaude(super.ref, super.bookId);

  ClaudeReadingContext? context;

  @override
  Future<void> askQuestion(
    String? selectedText,
    String question, {
    required ClaudeReadingContext readingContext,
    ClaudeReadingMode mode = ClaudeReadingMode.economical,
    ClaudePreparedQuestion? preparedQuestion,
  }) async {
    context = readingContext;
    state = ClaudeState(
      messages: [
        ClaudeMessage(
          question: question,
          answer: 'Respuesta simulada',
          createdAt: DateTime(2026),
        ),
      ],
    );
  }
}

Future<RecordingHighlights> openReader(
  WidgetTester tester,
  FakeReaderWebView view,
  Size size, {
  bool completed = false,
  MemoryStore? store,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  late RecordingHighlights highlights;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (store != null)
          characterStoreProvider.overrideWith((ref, id) => store),
        claudeServiceProvider.overrideWithValue(FakeClaudeService()),
        readerContentLoaderProvider.overrideWithValue(
          FakeContentLoader(completed),
        ),
        readerWebViewFactoryProvider.overrideWithValue(() => view),
        bookHighlightsProvider.overrideWith(
          (ref, bookId) => highlights = RecordingHighlights(ref),
        ),
        bookNotesProvider.overrideWith((ref, bookId) => FakeNotes(ref)),
        progressProvider.overrideWith((ref, bookId) => FakeProgress(ref)),
        claudeProvider.overrideWith(
          (ref, bookId) => RecordingClaude(ref, bookId),
        ),
      ],
      child: const MaterialApp(home: ReaderScreen(bookId: 'book')),
    ),
  );
  await tester.pumpAndSettle();
  return highlights;
}

void main() {
  testWidgets(
    'Named full map and a selected character only charge on explicit analysis',
    (tester) async {
      final store = MemoryStore();
      final view = FakeReaderWebView()
        ..claudeContext = {
          'cutoffCfi': 'epubcfi(4)',
          'chapterNumber': 34,
          'sections': [
            {'href': 'one', 'text': sample},
          ],
        };
      await openReader(
        tester,
        view,
        const Size(1200, 840),
        store: store,
        completed: true,
      );
      view.events.add(
        const ReaderWebMessage(
          'Relocated',
          '{"cfi":"epubcfi(4)","percentage":99}',
        ),
      );
      await tester.pump();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Claude');
      await tap('Mapa de personajes');
      expect(view.scripts.last, endsWith('null, true)'));
      expect(find.textContaining('Coste estimado'), findsOneWidget);
      expect(find.text('Mapa hasta capítulo 34'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Cumbres completo');
      expect(store.calls, 0);
      await tap('Generar mapa');
      expect(store.saved.versions.single.title, 'Cumbres completo');
      expect(store.saved.versions.single.whole, true);
      await tap('Ver mapas del libro (1) · 100 %');
      await tester.tap(find.text('Cumbres completo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Cerrar mapa'));
      await tester.pumpAndSettle();
      view.select('claude', text: 'Luz');
      await tester.pumpAndSettle();
      await tap('Mapa de personajes');
      expect(find.text('Se muda a Madrid.'), findsOneWidget);
      expect(store.calls, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final width in [360.0, 1200.0]) {
    testWidgets(
      'Reader map confirms cost, opens evidence and returns at $width',
      (tester) async {
        final store = MemoryStore();
        final view = FakeReaderWebView()
          ..claudeContext = {
            'cutoffCfi': 'epubcfi(4)',
            'sections': [
              {'href': 'one', 'text': sample},
            ],
          };
        await openReader(tester, view, Size(width, 840), store: store);
        view.events.add(
          const ReaderWebMessage(
            'Relocated',
            '{"cfi":"epubcfi(4)","percentage":32}',
          ),
        );
        await tester.pump();
        Future<void> tap(String label) async {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await tap('Claude');
        await tap('Mapa de personajes');
        expect(find.textContaining('USD'), findsOneWidget);
        expect(find.byType(TextFormField), findsOneWidget);
        await tap('Cancelar');
        expect(store.calls, 0);
        await tap('Claude');
        await tap('Mapa de personajes');
        await tap('Generar mapa');
        expect(store.calls, 1);
        await tap('Luz');
        await tap('Se muda a Madrid.');
        expect(find.text('«se muda a Madrid»'), findsOneWidget);
        await tap('Ir al texto');
        expect(view.scripts.last, startsWith('goToSearchResult'));
        await tap('Volver a la lectura');
        expect(view.scripts.last, 'goToCfi("epubcfi(4)")');
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'Completed books keep the saved page and show a full green bar after relocation',
    (tester) async {
      final view = FakeReaderWebView();
      await openReader(tester, view, const Size(390, 844), completed: true);
      expect(view.loadedHtml, contains('"cfi":"saved"'));
      view.events.add(
        ReaderWebMessage(
          'Relocated',
          jsonEncode({'cfi': 'page', 'percentage': 12}),
        ),
      );
      await tester.pump();
      expect(find.text('100% leído'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: find.byType(BookProgressBar),
          matching: find.byType(LinearProgressIndicator),
        ),
      );
      expect(bar.value, 1);
      expect(bar.color, completedBookColor);
    },
  );

  for (final width in [390.0, 800.0, 1440.0]) {
    testWidgets(
      'Reader restores progress without rebuilding WebView at $width',
      (tester) async {
        final view = FakeReaderWebView();
        await openReader(tester, view, Size(width, 844));
        expect(view.loadedHtml, contains('"cfi":"saved"'));
        final builds = view.builds;
        for (final pct in [null, 47]) {
          view.events.add(
            ReaderWebMessage(
              'Relocated',
              jsonEncode({'cfi': 'page', 'percentage': pct}),
            ),
          );
          await tester.pump();
          expect(find.text('${pct ?? 43}% leído'), findsOneWidget);
          expect(view.builds, builds);
        }
      },
    );
  }
  testWidgets(
    'Claude selection preserves its range and receives the extracted prefix',
    (tester) async {
      final view = FakeReaderWebView()
        ..claudeContext = {
          'cutoffCfi': 'epubcfi(/6/2!/4/2/1:9)',
          'sections': [
            {'href': 'one.xhtml', 'text': 'A passage', 'isCurrent': true},
          ],
        };
      await openReader(tester, view, const Size(390, 844));
      view.scripts.clear();
      view.select('claude');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preguntar a Claude'));
      await tester.pumpAndSettle();
      expect(
        view.scripts.single,
        'requestClaudeContext(1, "epubcfi(/6/2!/4/2:0,/1:0,/1:9)")',
      );
      expect(
        find.textContaining('Hasta el final del fragmento seleccionado'),
        findsOneWidget,
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(ClaudeChatSheet),
          matching: find.byType(TextField),
        ),
        'Explain this',
      );
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Enviar pregunta'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderScreen)),
      );
      final notifier =
          container.read(claudeProvider('book').notifier) as RecordingClaude;
      expect(notifier.context!.cutoffCfi, view.claudeContext!['cutoffCfi']);
      expect(notifier.context!.sections.single.text, 'A passage');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Claude opened from the toolbar uses the current page start', (
    tester,
  ) async {
    final view = FakeReaderWebView()
      ..claudeContext = {
        'cutoffCfi': 'epubcfi(/6/2!/4/2/1:5)',
        'sections': <dynamic>[],
        'chapterNumber': 17,
        'spineIndex': 21,
        'percentage': 52,
      };
    await openReader(tester, view, const Size(1280, 800));
    view.events.add(
      ReaderWebMessage(
        'Relocated',
        jsonEncode({
          'cfi': 'epubcfi(/6/2!/4/2/1:5)',
          'href': 'one.xhtml',
          'percentage': 52,
        }),
      ),
    );
    view.scripts.clear();
    await tester.tap(find.text('Claude'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preguntar a Claude'));
    await tester.pumpAndSettle();
    expect(
      view.scripts.single,
      'requestClaudeContext(1, "epubcfi(/6/2!/4/2/1:5)")',
    );
    expect(
      find.textContaining('Hasta el inicio de la página actual'),
      findsOneWidget,
    );
    expect(find.textContaining('Capítulo 17 · 52% leído'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [360.0, 1200.0]) {
    testWidgets(
      'Claude validates, estimates and confirms a chapter range at $width',
      (tester) async {
        final view = FakeReaderWebView()
          ..claudeContext = {
            'labels': List.generate(10, (index) => 'Capítulo ${index + 1}'),
          };
        await openReader(tester, view, Size(width, 844));
        view.scripts.clear();
        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.text('Claude'));
        expect(find.text('Mapa de personajes'), findsOneWidget);
        expect(find.text('Preguntar a Claude'), findsOneWidget);
        await tap(find.text('Resumen por capítulos'));
        expect(view.scripts.single, endsWith('null, null, false, {})'));
        expect(find.text('Calcular coste'), findsOneWidget);
        await tap(find.byKey(const ValueKey('Capítulo inicial')));
        await tap(find.text('Capítulo 5').last);
        expect(find.textContaining('no puede ser posterior'), findsOneWidget);
        expect(find.text('Calcular coste'), findsNothing);
        expect(view.scripts, hasLength(1));
        await tap(find.byKey(const ValueKey('Capítulo final')));
        await tap(find.text('Capítulo 8').last);
        view.claudeContext = {
          'cutoffCfi': 'epubcfi(8)',
          'sections': [
            {
              'href': 'text.xhtml',
              'text': 'Texto de los capítulos cinco a ocho.',
            },
          ],
        };
        await tap(find.text('Calcular coste'));
        expect(view.scripts.last, endsWith('{"range":{"first":4,"last":7}})'));
        final container = ProviderScope.containerOf(
          tester.element(find.byType(ReaderScreen)),
        );
        final notifier =
            container.read(claudeProvider('book').notifier) as RecordingClaude;
        expect(notifier.context, isNull);
        expect(find.textContaining('Coste máximo estimado'), findsOneWidget);
        await tap(find.text('Generar resumen'));
        expect(
          notifier.context!.sections.single.text,
          'Texto de los capítulos cinco a ocho.',
        );
        expect(
          find.text('Resumen por capítulos · Capítulo 5 – Capítulo 8'),
          findsOneWidget,
        );
        expect(find.text('Respuesta simulada'), findsOneWidget);
        await tap(find.byKey(const ValueKey('Capítulo inicial')));
        await tap(find.text('Capítulo 8').last);
        expect(find.text('Generar resumen'), findsNothing);
        expect(find.text('Calcular coste'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('A reader extraction failure blocks the Claude question', (
    tester,
  ) async {
    final view = FakeReaderWebView()..claudeError = 'Invalid position';
    await openReader(tester, view, const Size(390, 844));
    view.select('claude');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preguntar a Claude'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byType(ClaudeChatSheet),
              matching: find.byType(TextField),
            ),
          )
          .enabled,
      false,
    );
    expect(find.textContaining('Invalid position'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets(
      'EPUB footnotes open without moving the reader at width ${size.width}',
      (tester) async {
        final view = FakeReaderWebView();
        await openReader(tester, view, size);
        view.scripts.clear();
        view.events.add(
          ReaderWebMessage(
            'Footnote',
            jsonEncode({'requestId': '1', 'label': '[1]', 'loading': true}),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Nota [1]'), findsOneWidget);
        expect(find.text('Leyendo nota…'), findsOneWidget);
        view.events.add(
          ReaderWebMessage(
            'Footnote',
            jsonEncode({
              'requestId': '1',
              'label': '[1]',
              'text': 'La explicación del autor.\n\nOtro párrafo.',
            }),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('La explicación del autor.\n\nOtro párrafo.'),
          findsOneWidget,
        );
        expect(find.text('Leyendo nota…'), findsNothing);
        expect(view.scripts, isEmpty);
        await tester.tap(find.text('Cerrar'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byKey(const Key('reader-webview')), findsOneWidget);
        expect(view.scripts, isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        expect(view.scripts, ['prevPage()']);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final option in HighlightColorOption.values) {
      testWidgets(
        'Choosing ${option.label} saves its type at width ${size.width}',
        (tester) async {
          final view = FakeReaderWebView();
          final highlights = await openReader(tester, view, size);
          view.scripts.clear();

          view.select('highlight');
          await tester.pumpAndSettle();
          expect(highlights.saved, isEmpty);
          expect(view.scripts, isEmpty);
          expect(find.text('Tipo de highlight'), findsOneWidget);

          await tester.tap(find.text(option.label));
          await tester.pumpAndSettle();
          expect(highlights.saved.single.color, option.value);
          expect(highlights.saved.single.text, 'A passage');
          expect(highlights.saved.single.cfi, 'epubcfi(/6/2!/4/2:0,/1:0,/1:9)');
          expect(view.scripts.single, contains(option.value));
          expect(find.text('Highlight guardado'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets(
      'Dismissing the type picker never saves at width ${size.width}',
      (tester) async {
        final view = FakeReaderWebView();
        final highlights = await openReader(tester, view, size);
        view.scripts.clear();
        view.select('highlight');
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(highlights.saved, isEmpty);
        expect(view.scripts, isEmpty);
        await tester.pumpWidget(const SizedBox());
        expect(view.disposed, isTrue);
      },
    );
  }

  testWidgets('Closing a pending footnote ignores its delayed response', (
    tester,
  ) async {
    final view = FakeReaderWebView();
    await openReader(tester, view, const Size(390, 844));
    view.events.add(
      ReaderWebMessage(
        'Footnote',
        jsonEncode({'requestId': '1', 'label': '[1]', 'loading': true}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    view.events.add(
      ReaderWebMessage(
        'Footnote',
        jsonEncode({'requestId': '1', 'label': '[1]', 'text': 'Late note.'}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Older footnote responses cannot replace a newer note', (
    tester,
  ) async {
    final view = FakeReaderWebView();
    await openReader(tester, view, const Size(1280, 800));
    for (final id in ['1', '2']) {
      view.events.add(
        ReaderWebMessage(
          'Footnote',
          jsonEncode({'requestId': id, 'label': '[$id]', 'loading': true}),
        ),
      );
    }
    view.events.add(
      ReaderWebMessage(
        'Footnote',
        jsonEncode({'requestId': '1', 'label': '[1]', 'text': 'Older note.'}),
      ),
    );
    view.events.add(
      ReaderWebMessage(
        'Footnote',
        jsonEncode({
          'requestId': '2',
          'label': '[2]',
          'error': 'No se pudo leer la nota del EPUB.',
        }),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Nota [2]'), findsOneWidget);
    expect(find.text('Older note.'), findsNothing);
    expect(find.text('No se pudo leer la nota del EPUB.'), findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    view.scripts.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(view.scripts, ['nextPage()']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A failed save does not render or report a saved highlight', (
    tester,
  ) async {
    final view = FakeReaderWebView();
    final highlights = await openReader(tester, view, const Size(1280, 800));
    highlights.failSave = true;
    view.scripts.clear();
    view.select('highlight');
    await tester.pumpAndSettle();
    await tester.tap(find.text(HighlightColorOption.beautiful.label));
    await tester.pumpAndSettle();
    expect(view.scripts, isEmpty);
    expect(
      find.textContaining('No se pudo guardar el highlight:'),
      findsOneWidget,
    );
    expect(find.text('Highlight guardado'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Windows fullscreen preserves the page and restores the window', (
    tester,
  ) async {
    const channel = MethodChannel('com.rucio/window');
    final calls = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'setFullscreen');
      calls.add(call.arguments as bool);
      return null;
    });
    final view = FakeReaderWebView();
    await openReader(tester, view, const Size(1280, 800));
    view.scripts.clear();
    await tester.tap(find.byIcon(Icons.fullscreen));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(BookProgressBar), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 400));
    await mouse.moveTo(const Offset(600, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.fullscreen_exit));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(BookProgressBar), findsOneWidget);
    await mouse.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(view.scripts, isEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(calls, [true, false, true, false, true, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Page shortcuts and toolbar visibility use the common renderer', (
    tester,
  ) async {
    final view = FakeReaderWebView();
    await openReader(tester, view, const Size(1280, 800));
    view.scripts.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(view.scripts, ['nextPage()', 'prevPage()']);
    view.events.add(const ReaderWebMessage('ToggleUI', ''));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    view.events.add(const ReaderWebMessage('ToggleUI', ''));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
