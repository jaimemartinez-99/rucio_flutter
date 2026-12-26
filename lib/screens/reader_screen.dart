import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/epub_footnote.dart';
import 'character_map_screen.dart';
import '../models/audio_page.dart';
import '../models/claude_reading_context.dart';
import '../providers/audiorucio_provider.dart';
import '../providers/highlights_provider.dart';
import '../providers/notes_provider.dart';
import '../providers/progress_provider.dart';
import '../providers/settings_provider.dart';
import '../services/reader_content_loader.dart';
import '../services/reader_webview.dart';
import '../services/vocablingo_service.dart';
import '../services/google_tts_service.dart';
import '../widgets/audiorucio_player.dart';
import '../widgets/book_progress_bar.dart';
import '../widgets/claude_chat_sheet.dart';
import '../widgets/claude_summary_sheet.dart';
import '../widgets/epub_footnote_dialog.dart';
import '../widgets/highlight_type_picker.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/search_panel.dart';
import '../widgets/rucio_loading.dart';
import '../widgets/settings_panel.dart';
import '../widgets/toc_drawer.dart';
import '../widgets/translation_sheet.dart';
import '../widgets/vocablingo_save_flow.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({super.key, required this.bookId, this.initialCfi});

  final String bookId;
  final String? initialCfi;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  ReaderContent? _readerContent;
  ReaderWebView? _webViewController;
  StreamSubscription<ReaderWebMessage>? _messageSubscription;
  StreamSubscription<String>? _errorSubscription;
  late final ProgressNotifier _progressNotifier;
  Timer? _readingTimer;
  DateTime? _readingStartedAt;
  Duration _sessionReadingTime = Duration.zero;
  final _percentage = ValueNotifier<double>(0);
  double get _progress => _percentage.value;
  String? _currentCfi;
  String? _referenceReturn;
  List<TocItem> _tocItems = [];
  bool _isLoading = true;
  String? _loadError;
  bool _showChrome = true;
  static const _window = MethodChannel('com.rucio/window');
  bool get _hasFullscreen => defaultTargetPlatform == TargetPlatform.windows;
  bool _fullscreen = false;
  bool _switchingWindow = false;
  bool _showExitButton = false;
  bool _showSearch = false;
  String _searchQuery = '';
  final List<SearchResult> _searchResults = [];
  final GlobalKey<SearchPanelState> _searchPanelKey = GlobalKey();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _readerFocusNode = FocusNode();
  final _footnote = ValueNotifier<EpubFootnote?>(null);
  bool _footnoteDialogOpen = false;
  AudioSession? _audioSession;
  final _readerViewportKey = GlobalKey();
  Size? _audioReaderSize;
  int _audioRequestId = 0;
  final Map<int, Completer<AudioPage?>> _audioRequests = {};
  int _claudeRequestId = 0;
  final Map<int, Completer<Map<String, dynamic>>> _claudeRequests = {};
  late final AppLifecycleListener _audioLifecycle;
  bool _appInForeground = true;

  @override
  void initState() {
    super.initState();
    _audioLifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _appInForeground = state == AppLifecycleState.resumed;
        if (_appInForeground && _audioSession != null && _currentCfi != null) {
          unawaited(
            _webViewController?.runJavaScript(
              'goToCfi(${jsonEncode(_currentCfi)})',
            ),
          );
        }
      },
    );
    _progressNotifier = ref.read(progressProvider(widget.bookId).notifier);
    if (Platform.isAndroid) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
    unawaited(_loadBook());
  }

  Future<void> _loadBook() async {
    ReaderWebView? controller;
    try {
      controller = ref.read(readerWebViewFactoryProvider)();
      final settings = ref.read(settingsProvider.notifier);
      await Future.wait<void>([
        controller.initialize(),
        ref.read(readerContentLoaderProvider).load(widget.bookId).then((
          content,
        ) async {
          if (mounted) {
            _readerContent = content;
          } else {
            await content.dispose();
          }
        }),
        _progressNotifier.fetchProgress(),
        settings.initialized,
      ]);
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _webViewController = controller;
      _messageSubscription = controller.messages.listen(_onWebMessage);
      _errorSubscription = controller.errors.listen(_setLoadError);
      setState(() {});
      final reading = ref.read(settingsProvider);
      _percentage.value = _progressNotifier.percentage;
      final startup = jsonEncode({
        'css': reading.buildCss(),
        'twoColumns': reading.layout == ReadingLayout.twoColumns,
        'cfi': widget.initialCfi ?? _progressNotifier.lastCfi,
      }).replaceAll('<', r'\u003c');
      await controller.loadHtml(
        _readerContent!.html.replaceFirst(
          'var startup = {};',
          'var startup = $startup;',
        ),
      );
    } catch (error) {
      await _messageSubscription?.cancel();
      await _errorSubscription?.cancel();
      await controller?.dispose();
      _webViewController = null;
      await _readerContent?.dispose();
      _readerContent = null;
      _setLoadError('No se pudo abrir el libro: $error');
    }
  }

  void _onWebMessage(ReaderWebMessage event) {
    if (!mounted) return;
    try {
      final message = event.message;
      switch (event.channel) {
        case 'ClaudeContext':
          final data = jsonDecode(message) as Map<String, dynamic>;
          final request = _claudeRequests.remove(data['requestId']);
          if (request == null) return;
          if (data['error'] is String) {
            request.completeError(StateError(data['error'] as String));
          } else {
            try {
              request.complete(data['context'] as Map<String, dynamic>);
            } catch (_) {
              request.completeError(
                StateError('No se pudo obtener el texto leído.'),
              );
            }
          }
        case 'AudioPage':
          final data = jsonDecode(message) as Map<String, dynamic>;
          final request = _audioRequests.remove(data['requestId']);
          if (request == null) return;
          if (data['error'] is String) {
            request.completeError(AudioRucioException(data['error'] as String));
          } else {
            final page = data['page'];
            request.complete(
              page == null
                  ? null
                  : AudioPage.fromJson(page as Map<String, dynamic>),
            );
          }
        case 'ReaderReady':
          unawaited(_onReaderReady());
        case 'Relocated':
          final data = jsonDecode(message) as Map<String, dynamic>;
          final cfi = data['cfi'] as String? ?? '';
          final audioPage = _audioSession == null
              ? null
              : ref.read(audioRucioProvider(_audioSession!)).page;
          if (audioPage != null && audioPage.startCfi != cfi) return;
          final percentage =
              (data['percentage'] as num?)?.toDouble() ?? _progress;
          if (cfi.isEmpty || (cfi == _currentCfi && percentage == _progress)) {
            return;
          }
          _currentCfi = cfi;
          _percentage.value = percentage;
          _progressNotifier.saveProgress(cfi, percentage);
        case 'Toc':
          final data = jsonDecode(message) as List<dynamic>;
          _tocItems = data
              .map((item) => TocItem.fromJson(item as Map<String, dynamic>))
              .toList();
        case 'SearchResults':
          final data = jsonDecode(message) as List<dynamic>;
          final results = data
              .map(
                (item) => SearchResult.fromJson(item as Map<String, dynamic>),
              )
              .toList();
          setState(() {
            _searchResults
              ..clear()
              ..addAll(results);
          });
          _searchPanelKey.currentState?.updateResults(results);
        case 'SelectionAction':
          unawaited(_onSelectionAction(message));
        case 'NoteTapped':
          _openNote(message);
        case 'Footnote':
          _onFootnote(message);
        case 'ToggleUI':
          if (_audioSession == null) _toggleAppBar();
        case 'ReaderError':
          _setLoadError(message);
      }
    } catch (error) {
      _showMessage('No se pudo procesar la acción del lector: $error');
    }
  }

  void _onFootnote(String message) {
    final note = EpubFootnote.fromJson(
      jsonDecode(message) as Map<String, dynamic>,
    );
    if (note.isLoading) {
      _footnote.value = note;
      if (_footnoteDialogOpen) return;
      _footnoteDialogOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (context) => EpubFootnoteDialog(footnote: _footnote),
        ).whenComplete(() {
          _footnoteDialogOpen = false;
          if (mounted) _readerFocusNode.requestFocus();
        }),
      );
    } else if (_footnoteDialogOpen &&
        _footnote.value?.requestId == note.requestId) {
      _footnote.value = note;
    }
  }

  Future<void> _onReaderReady() async {
    final controller = _webViewController;
    if (controller == null || !_isLoading) return;
    _startReadingTimer();
    setState(() => _isLoading = false);
    try {
      await Future.wait([
        _injectHighlights(controller),
        _injectNotes(controller),
      ]);
    } catch (error) {
      if (mounted) {
        _showMessage('No se pudieron cargar las anotaciones: $error');
      }
    }
  }

  Future<void> _onSelectionAction(String message) async {
    if (!mounted) return;
    try {
      final data = jsonDecode(message) as Map<String, dynamic>;
      final text = data['text'] as String?;
      final cfi = data['cfiRange'] as String?;
      if (text == null || text.trim().isEmpty) return;
      switch (data['action']) {
        case 'highlight':
          if (cfi != null && cfi.isNotEmpty) {
            await _chooseHighlightColor(cfi, text);
          }
        case 'note':
          if (cfi != null && cfi.isNotEmpty) await _createNote(cfi, text);
        case 'claude':
          await _showClaudeMenu(selectedText: text, selectedCfi: cfi);
        case 'translate':
          _showTranslation(text);
        case 'vocablingo':
          await _saveToVocablingo(text);
      }
    } catch (error) {
      _showMessage('No se pudo completar la acción: $error');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _setLoadError(String error) {
    debugPrint('Reader error: $error');
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _loadError = error;
    });
  }

  Future<void> _saveToVocablingo(String text) async {
    await saveToVocablingo(
      context,
      service: ref.read(vocablingoServiceProvider),
      selection: text,
      email: Supabase.instance.client.auth.currentUser?.email,
    );
  }

  Future<void> _chooseHighlightColor(String cfiRange, String text) async {
    final color = await showHighlightTypePicker(context);
    if (color != null && mounted) {
      await _addHighlight(cfiRange, text, color.value);
    }
  }

  Future<void> _addHighlight(String cfiRange, String text, String color) async {
    try {
      await ref
          .read(bookHighlightsProvider(widget.bookId).notifier)
          .addHighlight(cfiRange, text, color: color);
      if (mounted) {
        await _webViewController?.runJavaScript(
          'renderHighlights(${jsonEncode([
            {'cfi_range': cfiRange, 'color': color},
          ])})',
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Highlight guardado'),
            duration: Duration(seconds: 1),
          ),
        );
      }
    } catch (error) {
      _showMessage('No se pudo guardar el highlight: $error');
    }
  }

  Future<void> _injectHighlights(ReaderWebView controller) async {
    final notifier = ref.read(bookHighlightsProvider(widget.bookId).notifier);
    await notifier.fetchHighlights();
    if (!mounted || _webViewController != controller) return;
    final highlights = ref
        .read(bookHighlightsProvider(widget.bookId))
        .highlights;
    if (highlights.isNotEmpty) {
      final json = highlights
          .map((h) => {'cfi_range': h.cfiRange, 'color': h.color})
          .toList();
      await controller.runJavaScript('renderHighlights(${jsonEncode(json)})');
    }
  }

  Future<void> _createNote(String cfiRange, String selectedText) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => NoteEditorSheet(
        selectedText: selectedText,
        onSave: (content, color) async {
          final note = await ref
              .read(bookNotesProvider(widget.bookId).notifier)
              .addNote(
                cfiRange: cfiRange,
                content: content,
                selectedText: selectedText,
                color: color,
              );
          await _webViewController?.runJavaScript(
            'renderNotes(${jsonEncode([
              {'id': note.id, 'cfi_range': note.cfiRange, 'color': note.color},
            ])})',
          );
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Nota guardada')));
          }
        },
      ),
    );
  }

  Future<void> _injectNotes(ReaderWebView controller) async {
    final notifier = ref.read(bookNotesProvider(widget.bookId).notifier);
    await notifier.fetchNotes();
    if (!mounted || _webViewController != controller) return;
    final notes = ref.read(bookNotesProvider(widget.bookId)).notes;
    if (notes.isEmpty) return;
    await controller.runJavaScript(
      'renderNotes(${jsonEncode(notes.map((note) => {'id': note.id, 'cfi_range': note.cfiRange, 'color': note.color}).toList())})',
    );
  }

  void _openNote(String noteId) {
    final notes = ref.read(bookNotesProvider(widget.bookId)).notes;
    final matches = notes.where((note) => note.id == noteId);
    if (matches.isEmpty) return;
    final note = matches.first;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => NoteEditorSheet(
        note: note,
        onSave: (content, color) async {
          await ref
              .read(bookNotesProvider(widget.bookId).notifier)
              .updateNote(note.id, content: content, color: color);
          await _webViewController?.runJavaScript(
            'rendition.annotations.remove(${jsonEncode(note.cfiRange)}, "underline"); renderNotes(${jsonEncode([
              {'id': note.id, 'cfi_range': note.cfiRange, 'color': color},
            ])})',
          );
        },
        onDelete: () async {
          await ref
              .read(bookNotesProvider(widget.bookId).notifier)
              .deleteNote(note.id);
          await _webViewController?.runJavaScript(
            'rendition.annotations.remove(${jsonEncode(note.cfiRange)}, "underline")',
          );
        },
      ),
    );
  }

  Future<void> _showClaudeMenu({
    String? selectedText,
    String? selectedCfi,
  }) async {
    final tool = await showModalBottomSheet<_ClaudeTool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final option in _ClaudeTool.values)
              ListTile(
                leading: Icon(option.icon),
                title: Text(option.label),
                subtitle:
                    selectedText != null && option == _ClaudeTool.characters
                    ? Text(
                        'Ficha de personaje · $selectedText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : null,
                onTap: () => Navigator.pop(context, option),
              ),
          ],
        ),
      ),
    );
    if (!mounted || tool == null) return;
    switch (tool) {
      case _ClaudeTool.ask:
        _showClaudeChat(selectedText, selectedCfi: selectedCfi);
      case _ClaudeTool.characters:
        await _openCharacterMap(lookup: selectedText);
      case _ClaudeTool.summary:
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => ClaudeSummarySheet(
            bookId: widget.bookId,
            loadChapters: () async {
              final data = await _requestClaudeData('null, null, false, {}');
              return (data['labels'] as List).cast<String>();
            },
            loadRange: (first, last, label) async {
              final range = jsonEncode({
                'range': {'first': first, 'last': last},
              });
              final data = await _requestClaudeData(
                'null, null, false, $range',
              );
              return ClaudeReadingContext(
                cutoffCfi: data['cutoffCfi'] as String,
                location: label,
                boundaryLabel: 'Resumen por capítulos · $label',
                sections: (data['sections'] as List)
                    .cast<Map<String, dynamic>>()
                    .map(ClaudeContextSection.fromJson)
                    .toList(growable: false),
              );
            },
          ),
        );
    }
  }

  void _showClaudeChat(String? selectedText, {String? selectedCfi}) {
    final cutoff = selectedCfi ?? _currentCfi;
    final location = _claudeReadingContext;
    final percentage = _progress;
    final boundary = selectedCfi == null
        ? 'Hasta el inicio de la página actual'
        : 'Hasta el final del fragmento seleccionado';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.55,
          maxChildSize: 0.95,
          expand: false,
          builder: (ctx, scrollController) => ClaudeChatSheet(
            bookId: widget.bookId,
            selectedText: selectedText,
            loadReadingContext: () =>
                _requestClaudeContext(cutoff, location, boundary, percentage),
            boundaryLabel: boundary,
            scrollController: scrollController,
          ),
        ),
      ),
    );
  }

  Future<void> _openCharacterMap({String? lookup}) async {
    final cutoff = _currentCfi;
    final location = _claudeReadingContext;
    final progress = _progress;
    final target = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: false,
      builder: (_) => Dialog.fullscreen(
        child: CharacterMapScreen(
          lookup: lookup,
          session: (
            book: widget.bookId,
            completedBook:
                lookup == null &&
                (_readerContent?.book?.isCompleted == true || progress >= 100),
            context: (whole) => _requestClaudeContext(
              cutoff,
              location,
              whole ? 'Libro completo' : 'Hasta el inicio de la página actual',
              progress,
              whole: whole,
            ),
            resolver: (verified) => (refs) async {
              final data = await _readPrefix(verified, refs: refs);
              return (data['ranges'] as List).cast<String>();
            },
          ),
        ),
      ),
    );
    if (!mounted || target == null) return;
    setState(() => _referenceReturn ??= cutoff);
    await _webViewController?.runJavaScript(
      'goToSearchResult(${jsonEncode(target)})',
    );
  }

  Future<Map<String, dynamic>> _readPrefix(
    String? cfi, {
    List<Map<String, dynamic>>? refs,
    bool whole = false,
  }) async {
    if (cfi == null || cfi.isEmpty) {
      throw StateError(
        'No se pudo determinar la posición de lectura. La consulta no se ha enviado.',
      );
    }
    final extra = whole
        ? ', null, true'
        : refs == null
        ? ''
        : ', ${jsonEncode(refs)}';
    return _requestClaudeData('${jsonEncode(cfi)}$extra');
  }

  Future<Map<String, dynamic>> _requestClaudeData(String arguments) async {
    final controller = _webViewController;
    if (!mounted || controller == null) {
      throw StateError('El lector no está disponible.');
    }
    final id = ++_claudeRequestId;
    final request = Completer<Map<String, dynamic>>();
    _claudeRequests[id] = request;
    try {
      final response = request.future.timeout(const Duration(seconds: 60));
      unawaited(
        controller
            .runJavaScript('requestClaudeContext($id, $arguments)')
            .catchError((Object error) {
              if (!request.isCompleted) {
                request.completeError(
                  StateError('No se pudo extraer el texto leído.'),
                );
              }
            }),
      );
      return await response;
    } finally {
      _claudeRequests.remove(id);
    }
  }

  Future<ClaudeReadingContext> _requestClaudeContext(
    String? cfi,
    String location,
    String boundary,
    double capturedPercentage, {
    bool whole = false,
  }) async {
    final data = await _readPrefix(cfi, whole: whole);
    final book = _readerContent?.book;
    final extractedPercentage = (data['percentage'] as num?)?.toDouble();
    final spineIndex = data['spineIndex'] as int?;
    final percentage =
        extractedPercentage ??
        (capturedPercentage > 0 || spineIndex == 0 ? capturedPercentage : null);
    return ClaudeReadingContext(
      cutoffCfi: data['cutoffCfi'] as String,
      sections: (data['sections'] as List)
          .map(
            (section) =>
                ClaudeContextSection.fromJson(section as Map<String, dynamic>),
          )
          .toList(growable: false),
      location: location,
      boundaryLabel: boundary,
      title: book?.title,
      author: book?.author,
      percentage: percentage,
      chapterNumber: data['chapterNumber'] as int?,
      spineIndex: spineIndex,
    );
  }

  String get _claudeReadingContext {
    final progress = _progress.toStringAsFixed(0);
    return 'approximately $progress% of the book';
  }

  void _showTranslation(String selectedText) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) =>
            TranslationSheet(selectedText: selectedText),
      ),
    );
  }

  void _showToc() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.9,
        minChildSize: 0.3,
        expand: false,
        builder: (ctx, scrollController) => TocDrawer(
          chapters: _tocItems,
          currentCfi: _currentCfi,
          onChapterSelected: (target) {
            _webViewController?.runJavaScript('goTo(${jsonEncode(target)})');
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  void _toggleAppBar() {
    if (!mounted) return;
    setState(() => _showChrome = !_showChrome);
  }

  Future<void> _toggleFullscreen() async {
    if (_switchingWindow) return;
    _switchingWindow = true;
    final enabled = !_fullscreen;
    try {
      await _window.invokeMethod<void>('setFullscreen', enabled);
      if (!mounted) return;
      if (enabled && _showSearch) _closeSearch();
      setState(() {
        _fullscreen = enabled;
        _showChrome = !enabled;
        _showExitButton = false;
      });
      _readerFocusNode.requestFocus();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo cambiar la pantalla completa.'),
          ),
        );
      }
    } finally {
      _switchingWindow = false;
    }
  }

  Widget _fullscreenButton() => IconButton(
    icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
    tooltip: _fullscreen
        ? 'Salir de pantalla completa (Esc)'
        : 'Pantalla completa (F11)',
    onPressed: _toggleFullscreen,
  );

  void _saveProgress() {
    ref.read(progressProvider(widget.bookId).notifier).flushProgress();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Progress saved'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  void _showSettings() {
    final controller = _webViewController;
    if (controller == null) return;

    final width = MediaQuery.of(context).size.width;

    if (width >= 600) {
      showModalBottomSheet(
        context: context,
        builder: (ctx) => SizedBox(
          width: 400,
          child: SettingsPanel(
            onStartAudio:
                (Platform.isWindows || Platform.isAndroid) && !_isLoading
                ? () {
                    Navigator.pop(ctx);
                    _startAudioRucio();
                  }
                : null,
            onCssChanged: (css) {
              controller.runJavaScript('setStyles(${jsonEncode(css)})');
            },
            onLayoutChanged: (layout) {
              controller.runJavaScript(
                "setPageLayout('${layout == ReadingLayout.twoColumns ? 'two' : 'one'}')",
              );
            },
          ),
        ),
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          expand: false,
          builder: (ctx, scrollController) => SettingsPanel(
            onStartAudio:
                (Platform.isWindows || Platform.isAndroid) && !_isLoading
                ? () {
                    Navigator.pop(ctx);
                    _startAudioRucio();
                  }
                : null,
            onCssChanged: (css) {
              controller.runJavaScript('setStyles(${jsonEncode(css)})');
            },
            onLayoutChanged: (layout) {
              controller.runJavaScript(
                "setPageLayout('${layout == ReadingLayout.twoColumns ? 'two' : 'one'}')",
              );
            },
          ),
        ),
      );
    }
  }

  Future<AudioPage?> _requestAudioPage(String? cfi) async {
    final controller = _webViewController;
    if (!mounted || controller == null) {
      throw const AudioRucioException('El lector se ha cerrado.');
    }
    final id = ++_audioRequestId;
    final completer = Completer<AudioPage?>();
    _audioRequests[id] = completer;
    try {
      final response = completer.future.timeout(const Duration(seconds: 20));
      unawaited(
        controller
            .runJavaScript('requestAudioPage($id, ${jsonEncode(cfi)})')
            .catchError((Object error) {
              if (!completer.isCompleted) {
                completer.completeError(
                  const AudioRucioException(
                    'No se pudo leer el texto del libro.',
                  ),
                );
              }
            }),
      );
      return await response;
    } finally {
      _audioRequests.remove(id);
    }
  }

  void _startAudioRucio() {
    if (_isLoading || _webViewController == null || _audioSession != null) {
      return;
    }
    if (_showSearch) _closeSearch();
    final book = _readerContent?.book;
    _audioReaderSize = _readerViewportKey.currentContext?.size;
    setState(() {
      _audioSession = AudioSession(
        userId: book?.userId ?? 'local',
        bookId: widget.bookId,
        initialCfi:
            _currentCfi ?? widget.initialCfi ?? _progressNotifier.lastCfi,
        book: book,
        readerCfi: () => _currentCfi,
        loadPage: _requestAudioPage,
        onPageChanged: (page) async {
          if (mounted) {
            _currentCfi = page.startCfi;
            _percentage.value = page.percentage ?? _progress;
            _progressNotifier.saveProgress(page.startCfi, _progress);
            if (_appInForeground) {
              await _webViewController?.runJavaScript(
                'goToCfi(${jsonEncode(page.startCfi)})',
              );
            }
          }
        },
      );
    });
  }

  void _exitAudioRucio() {
    if (!mounted || _audioSession == null) return;
    unawaited(_webViewController?.runJavaScript('closeAudioReader()'));
    setState(() {
      _audioSession = null;
      _audioReaderSize = null;
    });
  }

  void _toggleSearch() {
    if (_showSearch) {
      _closeSearch();
      return;
    }
    setState(() => _showSearch = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showSearch) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _closeSearch() {
    _searchFocusNode.unfocus();
    _searchPanelKey.currentState?.clear();
    setState(() {
      _showSearch = false;
      _searchQuery = '';
      _searchResults.clear();
    });
  }

  void _onSearchChanged(String query) {
    _searchQuery = query;
    if (query.trim().length < 2) {
      setState(() => _searchResults.clear());
      _searchPanelKey.currentState?.updateResults(const []);
      return;
    }
    _webViewController?.runJavaScript('searchBook(${jsonEncode(query)})');
  }

  void _onSearchResultTap(SearchResult result) {
    final target = result.cfi.isNotEmpty ? result.cfi : result.href;
    _webViewController?.runJavaScript(
      'goToSearchResult(${jsonEncode(target)})',
    );
    setState(() {
      _showSearch = false;
    });
    _searchFocusNode.unfocus();
  }

  void _startReadingTimer() {
    if (_readingTimer != null) return;
    _readingStartedAt = DateTime.now();
    _readingTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || _readingStartedAt == null) return;
      setState(() {
        _sessionReadingTime = DateTime.now().difference(_readingStartedAt!);
      });
    });
  }

  String get _readingTimeLabel {
    final minutes = _sessionReadingTime.inMinutes;
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${minutes % 60} min';
  }

  @override
  void dispose() {
    if (_fullscreen || _switchingWindow) {
      unawaited(
        _window
            .invokeMethod<void>('setFullscreen', false)
            .catchError((Object _) {}),
      );
    }
    _audioLifecycle.dispose();
    for (final request in _claudeRequests.values) {
      if (!request.isCompleted) {
        request.completeError(StateError('El lector se ha cerrado.'));
      }
    }
    _claudeRequests.clear();
    for (final request in _audioRequests.values) {
      if (!request.isCompleted) request.complete(null);
    }
    _audioRequests.clear();
    unawaited(_progressNotifier.flushProgress());
    unawaited(_readerContent?.dispose());
    unawaited(_messageSubscription?.cancel());
    unawaited(_errorSubscription?.cancel());
    unawaited(_webViewController?.dispose());
    _readingTimer?.cancel();
    _searchFocusNode.dispose();
    _readerFocusNode.dispose();
    _footnote.dispose();
    _percentage.dispose();
    if (Platform.isAndroid) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final completed = _readerContent?.book?.isCompleted ?? false;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 600;
    return Focus(
      focusNode: _readerFocusNode,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (_hasFullscreen &&
            event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.f11 ||
                (_fullscreen &&
                    event.logicalKey == LogicalKeyboardKey.escape))) {
          unawaited(_toggleFullscreen());
          return KeyEventResult.handled;
        }
        if (_showSearch || _audioSession != null || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          unawaited(_webViewController?.runJavaScript('prevPage()'));
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          unawaited(_webViewController?.runJavaScript('nextPage()'));
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: PopScope(
        canPop: _audioSession == null,
        onPopInvokedWithResult: (didPop, result) async {
          final session = _audioSession;
          if (didPop || session == null) return;
          await ref.read(audioRucioProvider(session)).close();
          _exitAudioRucio();
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: _showChrome && _audioSession == null
              ? AppBar(
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(28),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Row(
                        children: [
                          ValueListenableBuilder<double>(
                            valueListenable: _percentage,
                            builder: (context, value, _) => Text(
                              completed
                                  ? '100% leído'
                                  : '${value.toStringAsFixed(0)}% leído',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text('Sesión: $_readingTimeLabel'),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.home_outlined),
                      tooltip: 'Biblioteca',
                      onPressed: () => context.go('/'),
                    ),
                    if (_hasFullscreen) _fullscreenButton(),
                    IconButton(
                      icon: const Icon(Icons.save_outlined),
                      tooltip: 'Guardar progreso',
                      onPressed: _saveProgress,
                    ),
                    TextButton.icon(
                      onPressed: _isLoading ? null : _showClaudeMenu,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text('Claude'),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF10B981),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    PopupMenuButton<_ReaderTool>(
                      tooltip: 'Herramientas de lectura',
                      icon: const Icon(Icons.handyman_outlined),
                      onSelected: (tool) {
                        switch (tool) {
                          case _ReaderTool.search:
                            _toggleSearch();
                          case _ReaderTool.toc:
                            _showToc();
                          case _ReaderTool.settings:
                            _showSettings();
                          case _ReaderTool.audio:
                            _startAudioRucio();
                        }
                      },
                      itemBuilder: (context) => [
                        if ((Platform.isWindows || Platform.isAndroid) &&
                            !_isLoading)
                          const PopupMenuItem(
                            value: _ReaderTool.audio,
                            child: ListTile(
                              leading: Icon(Icons.headphones_outlined),
                              title: Text('Iniciar Audiorucio'),
                            ),
                          ),
                        const PopupMenuItem(
                          value: _ReaderTool.search,
                          child: ListTile(
                            leading: Icon(Icons.search),
                            title: Text('Buscar en el libro'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: _ReaderTool.toc,
                          child: ListTile(
                            leading: Icon(Icons.list),
                            title: Text('Índice'),
                          ),
                        ),
                        const PopupMenuItem(
                          value: _ReaderTool.settings,
                          child: ListTile(
                            leading: Icon(Icons.settings),
                            title: Text('Ajustes de lectura'),
                          ),
                        ),
                      ],
                    ),
                  ],
                )
              : null,
          body: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerHover: (event) {
              if (!_fullscreen || _showChrome || _audioSession != null) return;
              final show = event.localPosition.dy < (_showExitButton ? 64 : 24);
              if (show != _showExitButton) {
                setState(() => _showExitButton = show);
              }
            },
            child: Stack(
              key: _readerViewportKey,
              fit: StackFit.expand,
              children: [
                if (_loadError != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_loadError!, textAlign: TextAlign.center),
                    ),
                  )
                else if (_webViewController != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    right: _audioReaderSize == null ? 0 : null,
                    bottom: _audioReaderSize == null ? 0 : null,
                    width: _audioReaderSize?.width,
                    height: _audioReaderSize?.height,
                    child: _webViewController!.buildView(),
                  ),
                if (_isLoading)
                  const ColoredBox(
                    color: Color(0xFF0F0E17),
                    child: RucioLoading(),
                  ),
                if (!_fullscreen || _showChrome)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(2),
                      ),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _percentage,
                        builder: (_, value, _) => BookProgressBar(
                          percentage: value,
                          completed: completed,
                        ),
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: IgnorePointer(
                    ignoring: !_showSearch,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      offset: _showSearch ? Offset.zero : const Offset(-1.1, 0),
                      child: SizedBox(
                        width: isMobile ? screenWidth * 0.92 : 400,
                        child: Material(
                          color: const Color(0xFF1A1827),
                          elevation: 12,
                          child: SearchPanel(
                            key: _searchPanelKey,
                            initialQuery: _searchQuery,
                            focusNode: _searchFocusNode,
                            onSearch: _onSearchChanged,
                            onResultTap: _onSearchResultTap,
                            onClose: _toggleSearch,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_referenceReturn != null &&
                    !_showSearch &&
                    _audioSession == null)
                  Positioned(
                    bottom: 18,
                    left: 12,
                    right: 12,
                    child: Center(
                      child: Material(
                        color: const Color(0xff252336),
                        borderRadius: BorderRadius.circular(26),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: TextButton.icon(
                                icon: const Icon(Icons.undo),
                                label: const Text('Volver a la lectura'),
                                onPressed: () {
                                  _webViewController?.runJavaScript(
                                    'goToCfi(${jsonEncode(_referenceReturn)})',
                                  );
                                  setState(() => _referenceReturn = null);
                                },
                              ),
                            ),
                            IconButton(
                              tooltip: 'Quedarme aquí',
                              onPressed: () =>
                                  setState(() => _referenceReturn = null),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_fullscreen &&
                    !_showChrome &&
                    _showExitButton &&
                    _audioSession == null)
                  Positioned(
                    top: 4,
                    right: 8,
                    child: Material(
                      color: const Color(0xFF1A1827),
                      shape: const CircleBorder(),
                      child: _fullscreenButton(),
                    ),
                  ),
                if (_audioSession != null)
                  Positioned.fill(
                    child: AudioRucioPlayer(
                      session: _audioSession!,
                      onExit: _exitAudioRucio,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _ReaderTool { search, toc, settings, audio }

enum _ClaudeTool {
  characters('Mapa de personajes', Icons.hub_outlined),
  ask('Preguntar a Claude', Icons.chat_bubble_outline),
  summary('Resumen por capítulos', Icons.summarize_outlined);

  const _ClaudeTool(this.label, this.icon);

  final String label;
  final IconData icon;
}
