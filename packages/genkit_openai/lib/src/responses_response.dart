// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:convert';

import 'package:genkit/plugin.dart';

import 'responses_models.dart';
import 'schema_root.dart';

/// Key of the plugin's own entry in part and message metadata.
const openAIMetadataKey = 'openai';

/// Key, under [openAIMetadataKey], of the output item a part was read from.
const itemMetadataKey = 'item';

/// The status for the error [code] of a failed Responses API response.
///
/// Codes not known here map to UNKNOWN.
StatusCode responsesFailureStatus(Object? code) {
  switch (code) {
    case 'rate_limit_exceeded' || 'insufficient_quota':
      return StatusCode.resourceExhausted;
    case 'context_length_exceeded' || 'invalid_prompt':
      return StatusCode.invalidArgument;
    case 'server_error':
      return StatusCode.internal;
    case 'vector_store_timeout':
      return StatusCode.deadlineExceeded;
    case String() when code.contains('image'):
      return StatusCode.invalidArgument;
  }
  return StatusCode.unknown;
}

/// Maps a Responses API response object to a [ModelResponse].
///
/// [unwrapRoot] unwraps the text of a reply whose schema root was wrapped.
/// Throws for a failed or unfinished response, and UNIMPLEMENTED for an
/// output item that needs an action from the caller.
ModelResponse fromResponsesResponse(
  Map<String, dynamic> response, {
  required bool unwrapRoot,
}) {
  final status = _statusOf(response);
  if (status == 'failed') {
    final error = response['error'];
    final code = error is Map ? error['code'] : null;
    final message = error is Map ? error['message'] : null;
    throw GenkitException(
      'OpenAI Responses API request failed'
      '${code == null ? '' : ' ($code)'}: ${message ?? 'no error given'}',
      status: responsesFailureStatus(code),
      details: jsonEncode(error),
    );
  }
  if (status == 'queued' || status == 'in_progress') {
    throw GenkitException(
      'OpenAI returned a response that has not finished (status "$status").',
      status: StatusCode.internal,
    );
  }

  final output = (response['output'] as List? ?? const [])
      .whereType<Map>()
      .map((item) => item.cast<String, dynamic>())
      .toList();
  for (final item in output) {
    final type = item['type'];
    if (callerActionItemTypes.contains(type)) {
      throw GenkitException(
        'The response holds a "$type" item, which needs an action from the '
        'caller. The plugin does not support it.',
        status: StatusCode.unimplemented,
      );
    }
  }

  final parts = <Part>[];
  final refusals = <String>[];
  for (final item in output) {
    switch (item['type']) {
      case 'message':
        for (final entry in _entries(item['content'])) {
          switch (entry['type']) {
            case 'output_text':
              parts.add(TextPart(text: entry['text'] as String? ?? ''));
            case 'refusal':
              refusals.add(entry['refusal'] as String? ?? '');
          }
        }
      case 'reasoning':
        final summary = _entries(item['summary']);
        if (summary.isEmpty) {
          parts.add(_customPart(item));
        }
        for (final entry in summary) {
          parts.add(ReasoningPart(reasoning: entry['text'] as String? ?? ''));
        }
      default:
        parts.add(_customPart(item));
    }
  }

  var message = Message(role: Role.model, content: parts);
  if (unwrapRoot) message = unwrapMessage(message);

  final (finishReason, finishMessage) = _finish(response, status, refusals);
  return ModelResponse(
    finishReason: finishReason,
    finishMessage: finishMessage,
    message: message,
    usage: _usage(response['usage']),
    raw: response,
  );
}

/// A part for an output item with no Genkit equivalent. The item itself is
/// kept in the part's metadata.
CustomPart _customPart(Map<String, dynamic> item) => CustomPart(
  custom: {
    openAIMetadataKey: {'type': item['type']},
  },
  metadata: {
    openAIMetadataKey: {itemMetadataKey: item},
  },
);

List<Map<String, dynamic>> _entries(Object? list) => [
  if (list is List)
    for (final entry in list.whereType<Map>()) entry.cast<String, dynamic>(),
];

/// The status of [response]. One without a `status` failed if it holds an
/// error, is incomplete if it says why, and is completed otherwise.
Object _statusOf(Map<String, dynamic> response) {
  final Object? status = response['status'];
  if (status != null) return status;
  if (response['error'] != null) return 'failed';
  if (response['incomplete_details'] != null) return 'incomplete';
  return 'completed';
}

(FinishReason, String?) _finish(
  Map<String, dynamic> response,
  Object status,
  List<String> refusals,
) {
  if (refusals.isNotEmpty) return (FinishReason.blocked, refusals.join('\n'));
  final details = response['incomplete_details'];
  final reason = details is Map ? details['reason'] : null;
  return switch (status) {
    _ when reason == 'max_output_tokens' => (FinishReason.length, null),
    _ when reason == 'content_filter' => (
      FinishReason.blocked,
      'Response incomplete: content_filter.',
    ),
    'incomplete' => (
      FinishReason.other,
      'Response incomplete: ${reason ?? 'no reason given'}.',
    ),
    'cancelled' => (FinishReason.aborted, 'Response cancelled.'),
    'completed' => (FinishReason.stop, null),
    _ => (FinishReason.unknown, null),
  };
}

GenerationUsage? _usage(Object? usage) {
  if (usage is! Map) return null;
  final input = usage['input_tokens_details'];
  final output = usage['output_tokens_details'];
  return GenerationUsage(
    inputTokens: usage['input_tokens'] as int?,
    outputTokens: usage['output_tokens'] as int?,
    totalTokens: usage['total_tokens'] as int?,
    thoughtsTokens: output is Map ? output['reasoning_tokens'] as int? : null,
    cachedContentTokens: input is Map ? input['cached_tokens'] as int? : null,
  );
}
