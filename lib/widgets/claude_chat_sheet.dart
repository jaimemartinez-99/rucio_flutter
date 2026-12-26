import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/claude_provider.dart';
import '../models/claude_reading_context.dart';
import '../models/claude_retrieval.dart';
import '../models/claude_mode.dart';
import '../providers/claude_mode_provider.dart';
import '../services/claude_service.dart';
import 'claude_usage_summary.dart';

class ClaudeChatSheet extends ConsumerStatefulWidget {
  final String bookId;
  final String? selectedText;
  final Future<ClaudeReadingContext> Function() loadReadingContext;
  final String boundaryLabel;
  final ScrollController? scrollController;

  const ClaudeChatSheet({
    super.key,
    required this.bookId,
    this.selectedText,
    required this.loadReadingContext,
    required this.boundaryLabel,
    this.scrollController,
  });

  @override
  ConsumerState<ClaudeChatSheet> createState() => _ClaudeChatSheetState();
}

class _ClaudeChatSheetState extends ConsumerState<ClaudeChatSheet> {
  final _questionController = TextEditingController();
  late final ScrollController _scrollController;
  String? _error;
  var _isShowingHistory = false;
  var _isPreparingContext = true;
  ClaudeReadingContext? _readingContext;
  ClaudePreparedQuestion? _preparedQuestion;
  Timer? _estimateDebounce;
  CancelToken? _estimateCancel;
  int _estimateGeneration = 0;
  bool _isEstimating = false;
  bool _searchWeb = false;
  ({String question, String answer})? _previousTurn;
  final _latest = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scrollController = widget.scrollController ?? ScrollController();
    _questionController.addListener(_scheduleEstimate);
    Future.microtask(() {
      if (!mounted) return;
      ref.read(claudeProvider(widget.bookId).notifier).clearVisibleMessages();
      _prepareContext();
    });
  }

  Future<void> _prepareContext() async {
    _invalidateEstimate();
    setState(() {
      _isPreparingContext = true;
      _error = null;
      _readingContext = null;
    });
    try {
      await ref.read(claudeModeProvider.notifier).initialized;
      if (!mounted) return;
      final readingContext = await widget.loadReadingContext();
      if (!mounted) return;
      setState(() => _readingContext = readingContext);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error =
            'No se pudo adjuntar el texto leído: $error. La pregunta no se enviará sin un límite seguro.',
      );
    } finally {
      if (mounted) {
        setState(() => _isPreparingContext = false);
        _scheduleEstimate();
      }
    }
  }

  void _invalidateEstimate() {
    _estimateGeneration++;
    _estimateDebounce?.cancel();
    _estimateCancel?.cancel();
    _preparedQuestion = null;
    _isEstimating = false;
  }

  void _scheduleEstimate() {
    if (!mounted) return;
    setState(_invalidateEstimate);
    if (_readingContext == null ||
        _isPreparingContext ||
        _questionController.text.trim().isEmpty) {
      return;
    }
    _estimateDebounce = Timer(
      const Duration(milliseconds: 600),
      () => unawaited(_estimateQuestion()),
    );
  }

  Future<void> _estimateQuestion() async {
    if (_isEstimating) return;
    _estimateDebounce?.cancel();
    final readingContext = _readingContext;
    final question = _questionController.text.trim();
    if (readingContext == null || question.isEmpty) return;
    final generation = _estimateGeneration;
    final cancel = CancelToken();
    _estimateCancel = cancel;
    setState(() {
      _isEstimating = true;
      _error = null;
    });
    try {
      final prepared = await ref
          .read(claudeServiceProvider)
          .prepare(
            question,
            widget.selectedText,
            readingContext: readingContext,
            mode: ref.read(claudeModeProvider),
            cancelToken: cancel,
            searchWeb: _searchWeb,
            previousTurn: _previousTurn,
          );
      if (!mounted || generation != _estimateGeneration) return;
      setState(() => _preparedQuestion = prepared);
    } catch (error) {
      if (!mounted || generation != _estimateGeneration) return;
      setState(() => _error = 'No se pudo estimar el coste: $error');
    } finally {
      if (mounted && generation == _estimateGeneration) {
        setState(() => _isEstimating = false);
      }
    }
  }

  Future<void> _selectMode(ClaudeReadingMode mode) async {
    try {
      await ref.read(claudeModeProvider.notifier).select(mode);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'El modo se ha cambiado, pero no se pudo guardar la preferencia.',
        );
      }
    }
  }

  @override
  void dispose() {
    _invalidateEstimate();
    _questionController.dispose();
    if (widget.scrollController == null) _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendQuestion() async {
    final question = _questionController.text.trim();
    final readingContext = _readingContext;
    final prepared = _preparedQuestion;
    if (question.isEmpty ||
        readingContext == null ||
        _isPreparingContext ||
        _isEstimating ||
        prepared == null ||
        prepared.question != question ||
        prepared.webEnabled != _searchWeb ||
        prepared.mode != ref.read(claudeModeProvider) ||
        ref.read(claudeProvider(widget.bookId)).isLoading) {
      return;
    }

    setState(() => _error = null);

    try {
      await ref
          .read(claudeProvider(widget.bookId).notifier)
          .askQuestion(
            widget.selectedText,
            question,
            readingContext: readingContext,
            mode: prepared.mode,
            preparedQuestion: prepared,
          );
      if (!mounted) return;
      final last = ref.read(claudeProvider(widget.bookId)).messages.lastOrNull;
      if (last != null && last.question == question) {
        _previousTurn = (question: question, answer: last.answer);
      }
      _questionController.clear();
      FocusScope.of(context).unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _latest.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 220),
          );
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showHistory() async {
    setState(() => _isShowingHistory = true);
    await ref.read(claudeProvider(widget.bookId).notifier).fetchHistory();
    if (!mounted) return;
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(claudeProvider(widget.bookId));
    final mode = ref.watch(claudeModeProvider);
    ref.listen(claudeModeProvider, (_, _) => _scheduleEstimate());

    final prepared = _preparedQuestion;
    final enabled =
        !_isPreparingContext && _readingContext != null && !state.isLoading;
    final theme = Theme.of(context);
    final conversation = <Widget>[
      const SizedBox(height: 12),
      Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: const Color(0xFF7C748E),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded, color: Color(0xFF10B981)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Claude',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            TextButton.icon(
              onPressed:
                  _isShowingHistory || state.isLoading || _isPreparingContext
                  ? null
                  : _showHistory,
              icon: const Icon(Icons.history_outlined, size: 18),
              label: const Text('Historial'),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: DropdownButtonFormField<ClaudeReadingMode>(
          key: ValueKey(mode),
          initialValue: mode,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            border: OutlineInputBorder(),
          ),
          items: [
            for (final option in ClaudeReadingMode.values)
              DropdownMenuItem(
                value: option,
                child: Text(
                  '${option.label} · ${option.modelLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: state.isLoading || _isPreparingContext
              ? null
              : (value) {
                  if (value != null) unawaited(_selectMode(value));
                },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Row(
          children: [
            const Icon(
              Icons.shield_outlined,
              size: 18,
              color: Color(0xFF10B981),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _isPreparingContext
                    ? 'Preparando el texto leído…'
                    : _readingContext == null
                    ? 'No se ha podido preparar el contexto'
                    : '${_readingContext!.readingPosition}\n${widget.boundaryLabel}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (!_isPreparingContext && _readingContext == null)
              TextButton(
                onPressed: _prepareContext,
                child: const Text('Reintentar'),
              ),
          ],
        ),
      ),
      if (widget.selectedText != null && widget.selectedText!.trim().isNotEmpty)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF252336),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '«${widget.selectedText!.trim()}»',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: const Color(0xFFB7B0C6)),
          ),
        ),

      if (state.messages.isEmpty &&
          enabled &&
          widget.selectedText != null &&
          _questionController.text.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              for (final prompt in [
                '¿Es real?',
                'Dame contexto histórico',
                'Explícame este pasaje',
              ])
                ActionChip(
                  label: Text(prompt),
                  onPressed: () => _questionController.text = prompt,
                ),
            ],
          ),
        ),
      for (final message in state.messages)
        Padding(
          key: identical(message, state.messages.last) ? _latest : null,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ClaudeMessageBubble(message: message),
        ),
      if (state.isLoading || _isPreparingContext)
        const LinearProgressIndicator(),
      if (_error != null || state.error != null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            _error ?? state.error!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      if (prepared?.retrieval != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _RetrievedPassages(retrieval: prepared!.retrieval!),
        ),
    ];
    final composer = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                avatar: const Icon(Icons.public, size: 18),
                label: const Text('Buscar en la web'),
                selected: _searchWeb,
                showCheckmark: false,
                selectedColor: const Color(0xFF12654F),
                onSelected: enabled
                    ? (value) {
                        _searchWeb = value;
                        _scheduleEstimate();
                      }
                    : null,
              ),
              if (_isEstimating)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (prepared == null &&
                  _questionController.text.trim().isNotEmpty &&
                  enabled)
                TextButton(
                  onPressed: _estimateQuestion,
                  child: const Text('Calcular'),
                ),
            ],
          ),
          if (_searchWeb)
            Text(
              'Hasta 2 búsquedas de 0,01 USD cada una.',
              style: theme.textTheme.bodySmall,
            ),
          if (prepared != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'Presupuesto estimado: ${prepared.estimatedMaxUsd.toStringAsFixed(6).replaceAll('.', ',')} USD${_searchWeb ? ' + tokens de resultados' : ''}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 4),
          TextField(
            controller: _questionController,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.send,
            enabled: enabled,
            decoration: InputDecoration(
              hintText: 'Escribe tu pregunta…',
              filled: true,
              fillColor: const Color(0xFF252336),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                onPressed: enabled && prepared != null && !_isEstimating
                    ? _sendQuestion
                    : null,
                color: const Color(0xFF10B981),
                icon: const Icon(Icons.send_rounded),
                tooltip: 'Enviar pregunta',
              ),
            ),
            onSubmitted: (_) => _sendQuestion(),
          ),
        ],
      ),
    );
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final thread = SingleChildScrollView(
            controller: _scrollController,
            child: Column(children: conversation),
          );
          return Column(
            children: [
              Expanded(child: thread),
              const Divider(height: 1),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.65,
                ),
                child: SingleChildScrollView(
                  primary: false,
                  reverse: true,
                  child: composer,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ClaudeMessageBubble extends StatelessWidget {
  final ClaudeMessage message;

  const ClaudeMessageBubble({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withAlpha(40),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                  bottomRight: Radius.circular(12),
                ),
              ),
              child: Text(message.question),
            ),
          ),
          const SizedBox(height: 8),
          MarkdownBody(
            data: message.answer,
            selectable: true,
            styleSheet: MarkdownStyleSheet(
              p: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.45),
            ),
          ),
          if (message.warning != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                message.warning!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
          for (final (index, source) in message.webSources.indexed)
            TextButton.icon(
              style: TextButton.styleFrom(alignment: Alignment.centerLeft),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(
                '[W${index + 1}] ${source.title} · ${source.url.host}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () async {
                try {
                  if (await launchUrl(
                    source.url,
                    mode: LaunchMode.externalApplication,
                  )) {
                    return;
                  }
                } catch (_) {}
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('No se pudo abrir la fuente.'),
                    ),
                  );
                }
              },
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              'Detalles de la respuesta',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClaudeUsageSummary(usage: message.usage, model: message.model),
              if (message.retrieval != null)
                _RetrievedPassages(retrieval: message.retrieval!)
              else if (message.sources.isNotEmpty)
                Text(
                  'Fuentes: ${message.sources.join(' · ')}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (message.boundaryLabel != null)
                Text(
                  message.boundaryLabel!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RetrievedPassages extends StatelessWidget {
  const _RetrievedPassages({required this.retrieval});

  final ClaudeRetrieval retrieval;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        title: Text(
          'Búsqueda local · ${retrieval.passages.length} ${retrieval.passages.length == 1 ? 'pasaje' : 'pasajes'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        subtitle: Text(
          '${retrieval.retrievedCharacters} de ${retrieval.sourceCharacters} caracteres de texto leído',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        children: [
          for (final passage in retrieval.passages)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '[${passage.id}] ${passage.label}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    passage.text.trim(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
