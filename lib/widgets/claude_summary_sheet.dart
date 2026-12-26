import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/claude_reading_context.dart';
import '../providers/claude_mode_provider.dart';
import '../providers/claude_provider.dart';
import '../services/claude_service.dart';
import 'claude_chat_sheet.dart';

class ClaudeSummarySheet extends ConsumerStatefulWidget {
  const ClaudeSummarySheet({
    super.key,
    required this.bookId,
    required this.loadChapters,
    required this.loadRange,
  });

  final String bookId;
  final Future<List<String>> Function() loadChapters;
  final Future<ClaudeReadingContext> Function(int, int, String) loadRange;

  @override
  ConsumerState<ClaudeSummarySheet> createState() => _ClaudeSummarySheetState();
}

class _ClaudeSummarySheetState extends ConsumerState<ClaudeSummarySheet> {
  final _cancel = CancelToken();
  List<String> _labels = [];
  int _first = 0;
  int _last = 0;
  String? _error;
  ClaudePreparedQuestion? _estimate;
  ClaudeMessage? _result;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(_initialize);
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await action();
    } on StateError catch (error) {
      _error = error.message;
    } on ClaudeServiceException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'No se pudo completar el resumen. Vuelve a intentarlo.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _initialize() async {
    await ref.read(claudeModeProvider.notifier).initialized;
    if (!mounted) return;
    _labels = await widget.loadChapters();
    if (_labels.isEmpty) {
      throw StateError('No se encontraron capítulos en el EPUB.');
    }
  }

  Future<void> _calculate() async {
    final label = _first == _last
        ? _labels[_first]
        : '${_labels[_first]} – ${_labels[_last]}';
    final range = await widget.loadRange(_first, _last, label);
    if (!mounted) return;
    _estimate = await ref
        .read(claudeServiceProvider)
        .prepareSummary(
          range,
          mode: ref.read(claudeModeProvider),
          cancelToken: _cancel,
        );
  }

  Future<void> _generate() async {
    final prepared = _estimate!;
    final provider = claudeProvider(widget.bookId);
    final notifier = ref.read(provider.notifier);
    notifier.clearVisibleMessages();
    await notifier.askQuestion(
      null,
      prepared.question,
      readingContext: prepared.readingContext,
      mode: prepared.mode,
      preparedQuestion: prepared,
    );
    if (!mounted) return;
    final response = ref.read(provider);
    _result = response.messages.lastOrNull;
    _error = response.error;
  }

  Widget _picker({required bool initial}) {
    final label = initial ? 'Capítulo inicial' : 'Capítulo final';
    return DropdownButtonFormField<int>(
      key: ValueKey(label),
      initialValue: initial ? _first : _last,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final (index, title) in _labels.indexed)
          DropdownMenuItem(
            value: index,
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _busy
          ? null
          : (index) {
              if (index == null) return;
              setState(() {
                if (initial) {
                  _first = index;
                } else {
                  _last = index;
                }
                _estimate = null;
                _result = null;
                _error = null;
              });
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(claudeModeProvider);
    final loading = ref.watch(
      claudeProvider(widget.bookId).select((s) => s.isLoading),
    );
    final invalid = _first > _last;
    final error = invalid
        ? 'El capítulo inicial no puede ser posterior al capítulo final.'
        : _error;
    final estimate = _estimate;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Resumen por capítulos',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Cerrar resumen',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (_labels.isNotEmpty) ...[
              const Text(
                'Se incluirán ambos capítulos y los intermedios, aunque aún no los hayas leído.',
              ),
              _picker(initial: true),
              _picker(initial: false),
            ],
            if (error != null)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_busy)
              const LinearProgressIndicator()
            else if (_labels.isEmpty)
              OutlinedButton(
                onPressed: () => _run(_initialize),
                child: const Text('Reintentar'),
              )
            else if (_result != null)
              ClaudeMessageBubble(message: _result!)
            else if (!invalid) ...[
              if (estimate == null)
                Text(
                  'Para calcular el coste, se enviará el texto del intervalo a Claude (${mode.modelLabel}).',
                )
              else
                Text(
                  '${estimate.mode.modelLabel} · ${estimate.inputTokens} tokens de entrada\nCoste máximo estimado: ${estimate.estimatedMaxUsd.toStringAsFixed(5)} USD',
                ),
              FilledButton.icon(
                onPressed: loading
                    ? null
                    : () => _run(estimate == null ? _calculate : _generate),
                icon: Icon(
                  estimate == null
                      ? Icons.calculate_outlined
                      : Icons.auto_awesome_outlined,
                ),
                label: Text(
                  estimate == null ? 'Calcular coste' : 'Generar resumen',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
