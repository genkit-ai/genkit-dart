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
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

/// Records the path and JSON body of every request it forwards.
class _Recorder extends http.BaseClient {
  final _inner = http.Client();
  final calls = <({String path, Map<String, dynamic> body})>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request is http.Request && request.body.isNotEmpty) {
      calls.add((
        path: request.url.path,
        body: (jsonDecode(request.body) as Map).cast<String, dynamic>(),
      ));
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

void main() {
  final apiKey = Platform.environment['OPENAI_API_KEY'];
  final skip = apiKey == null || apiKey.isEmpty
      ? 'OPENAI_API_KEY not set'
      : null;

  late _Recorder recorder;
  late Genkit ai;

  Genkit genkit({OpenAITransport? transport}) {
    recorder = _Recorder();
    final ai = Genkit(
      isDevEnv: false,
      plugins: [
        openAI(apiKey: apiKey, httpClient: recorder, transport: transport),
      ],
    );
    addTearDown(() async {
      await ai.shutdown();
      recorder.close();
    });
    return ai;
  }

  group('Responses API', () {
    setUp(() => ai = genkit());

    test('a Responses-only model answers by default', () async {
      final response = await ai.generate(
        model: openAI.model('gpt-5.3-codex'),
        prompt: 'Say hi.',
        config: OpenAIChatOptions(maxTokens: 256),
      );
      expect(response.error, isNull);
      expect(response.text, isNotEmpty);
      expect(recorder.calls.single.path, endsWith('/responses'));
    });

    test('structured output with an object root', () async {
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'Give the capital of France as {"city": ...}.',
        outputSchema: .map(.string(), .string()),
      );
      expect(response.output, {'city': 'Paris'});
    });

    test('structured output with a scalar root', () async {
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'What is 17 + 25? Answer with the number.',
        outputSchema: .integer(),
      );
      expect(response.output, 42);
    });

    test('the plugin option routes, and a request overrides it', () async {
      final ai = genkit(transport: OpenAITransport.responses);
      final viaPlugin = await ai.generate(
        model: openAI.model('gpt-5.4-nano'),
        prompt: 'Say hi.',
      );
      expect(viaPlugin.text, isNotEmpty);
      final viaChat = await ai.generate(
        model: openAI.model('gpt-5.4-nano'),
        prompt: 'Say hi.',
        config: OpenAIChatOptions(transport: 'chat_completions'),
      );
      expect(viaChat.text, isNotEmpty);
      expect(recorder.calls.map((c) => c.path.split('/').last), [
        'responses',
        'completions',
      ]);
    });
  }, skip: skip);
}
