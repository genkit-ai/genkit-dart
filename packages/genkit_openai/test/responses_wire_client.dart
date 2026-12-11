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

/// Wire helpers for the Responses transport tests.
library;

import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'fake_openai_server.dart';

/// A request the plugin sent: its path and decoded JSON body.
typedef WireCall = ({String path, Map<String, dynamic> body});

/// Records every POST the plugin sends into [calls].
///
/// `/responses` answers with [reply] (default: [responseJson] saying `ok`),
/// `/chat/completions` with a chat completion saying `ok`, and `GET /models`
/// with [modelIds].
MockClient responsesWire(
  List<WireCall> calls, {
  Map<String, dynamic> Function(Map<String, dynamic> body)? reply,
  List<String> modelIds = const [],
}) {
  return MockClient((request) async {
    if (request.url.path.endsWith('/models')) {
      return _json(modelList(modelIds));
    }
    final body = (jsonDecode(request.body) as Map).cast<String, dynamic>();
    calls.add((path: request.url.path, body: body));
    if (request.url.path.endsWith('/responses')) {
      return _json(reply?.call(body) ?? responseJson());
    }
    return _json(chatCompletion(content: 'ok'));
  });
}

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

/// A Responses API response object.
Map<String, dynamic> responseJson({
  List<Map<String, dynamic>>? output,
  String status = 'completed',
  Map<String, dynamic>? incompleteDetails,
  Map<String, dynamic>? error,
  Map<String, dynamic>? usage,
  String id = 'resp_test',
}) => {
  'id': id,
  'object': 'response',
  'status': status,
  'incomplete_details': incompleteDetails,
  'error': error,
  'output': output ?? [messageItem('ok')],
  'usage': ?usage,
};

/// An output `message` item with one `output_text` entry per text.
Map<String, dynamic> messageItem(
  Object text, {
  String id = 'msg_1',
  Map<String, dynamic> extra = const {},
}) => {
  'id': id,
  'type': 'message',
  'status': 'completed',
  'role': 'assistant',
  ...extra,
  'content': [
    for (final t in text is List ? text : [text])
      {'type': 'output_text', 'annotations': [], 'logprobs': [], 'text': t},
  ],
};

/// A live response recorded into `test/fixtures/responses/`.
Map<String, dynamic> fixture(String name) =>
    (jsonDecode(File('test/fixtures/responses/$name').readAsStringSync())
            as Map)
        .cast<String, dynamic>();

/// Matches a generate result that failed with [status], and whose error
/// message matches [message].
Matcher failedWith(StatusCode status, [Object? message]) =>
    isA<GenerateResult<Object?>>()
        .having((r) => r.finishReason, 'finishReason', FinishReason.failed)
        .having((r) => r.error?.status, 'error.status', status.wireName)
        .having((r) => r.error?.message, 'error.message', message ?? anything);
