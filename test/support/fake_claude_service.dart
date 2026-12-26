import 'dart:async';

import 'package:dio/dio.dart';
import 'package:rucio_flutter/models/claude_mode.dart';
import 'package:rucio_flutter/models/claude_reading_context.dart';
import 'package:rucio_flutter/models/claude_retrieval.dart';
import 'package:rucio_flutter/services/claude_service.dart';

class FakeClaudeService extends ClaudeService {
  final modes = <ClaudeReadingMode>[];
  final questions = <String>[];
  final previousTurns = <({String question, String answer})?>[];
  int inputTokens = 12000;
  bool failPreparation = false;
  Completer<void>? firstPreparation;
  ClaudeRetrieval? retrieval;

  @override
  Future<ClaudePreparedQuestion> prepareSummary(
    ClaudeReadingContext context, {
    required ClaudeReadingMode mode,
    CancelToken? cancelToken,
  }) => prepare(
    context.boundaryLabel,
    null,
    readingContext: context,
    mode: mode,
    cancelToken: cancelToken,
  );

  @override
  Future<ClaudePreparedQuestion> prepare(
    String question,
    String? selectedText, {
    required ClaudeReadingContext readingContext,
    ClaudeReadingMode mode = ClaudeReadingMode.economical,
    CancelToken? cancelToken,
    bool searchWeb = false,
    ({String question, String answer})? previousTurn,
  }) async {
    previousTurns.add(previousTurn);
    modes.add(mode);
    questions.add(question);
    if (modes.length == 1 && firstPreparation != null) {
      await firstPreparation!.future;
    }
    if (failPreparation) {
      throw const ClaudeServiceException('Token count unavailable');
    }
    return ClaudePreparedQuestion(
      question: question.trim(),
      selectedText: selectedText,
      readingContext: readingContext,
      mode: mode,
      inputTokens: inputTokens,
      request: {if (searchWeb) 'tools': []},
      retrieval: retrieval,
    );
  }
}
