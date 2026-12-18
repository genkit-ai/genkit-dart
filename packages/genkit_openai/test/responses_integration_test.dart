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

/// A 64x64 blue square.
const _bluePng =
    'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAS0lEQVR42u3PQQkAAA'
    'gAsetfWiP4FgYrsGqeExAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQ'
    'EBAQEBAQEBAQEBA4LMf88OL0EKXAAAAAAElFTkSuQmCC';

/// One page that reads `Invoice total: 4271`.
const _invoicePdf =
    'data:application/pdf;base64,'
    'JVBERi0xLjQKMSAwIG9iajw8L1R5cGUvQ2F0YWxvZy9QYWdlcyAyIDAgUj4+ZW5kb2'
    'JqCjIgMCBvYmo8PC9UeXBlL1BhZ2VzL0tpZHNbMyAwIFJdL0NvdW50IDE+PmVuZG9i'
    'agozIDAgb2JqPDwvVHlwZS9QYWdlL1BhcmVudCAyIDAgUi9NZWRpYUJveFswIDAgMz'
    'AwIDEwMF0vQ29udGVudHMgNCAwIFIvUmVzb3VyY2VzPDwvRm9udDw8L0YxIDUgMCBS'
    'Pj4+Pj4+ZW5kb2JqCjQgMCBvYmo8PC9MZW5ndGggNDk+PnN0cmVhbQpCVCAvRjEgMj'
    'QgVGYgMjAgNDAgVGQgKEludm9pY2UgdG90YWw6IDQyNzEpIFRqIEVUCmVuZHN0cmVh'
    'bWVuZG9iago1IDAgb2JqPDwvVHlwZS9Gb250L1N1YnR5cGUvVHlwZTEvQmFzZUZvbn'
    'QvSGVsdmV0aWNhPj5lbmRvYmoKeHJlZgowIDYKMDAwMDAwMDAwMCA2NTUzNSBmIAow'
    'MDAwMDAwMDA5IDAwMDAwIG4gCjAwMDAwMDAwNTIgMDAwMDAgbiAKMDAwMDAwMDEwMS'
    'AwMDAwMCBuIAowMDAwMDAwMjExIDAwMDAwIG4gCjAwMDAwMDAzMDUgMDAwMDAgbiAK'
    'dHJhaWxlcjw8L1NpemUgNi9Sb290IDEgMCBSPj4Kc3RhcnR4cmVmCjM2NgolJUVPRg'
    'o=';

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

    test('a Responses-only model streams', () async {
      final chunks = <GenerateResponseChunk<Object?>>[];
      final response = await ai.generate(
        model: openAI.model('gpt-5.3-codex'),
        prompt: 'Count from one to five in words.',
        config: OpenAIChatOptions(maxTokens: 512),
        onChunk: chunks.add,
      );
      expect(response.text, isNotEmpty);
      expect(chunks.length, greaterThan(1));
      expect(response.message!.metadata, {
        'openai': {'responseId': startsWith('resp_'), 'stored': false},
      });
    });

    group('tool loop', () {
      setUp(() {
        ai.defineTool(
          name: 'recordTotal',
          description: 'Records a total.',
          inputSchema: .map(.string(), .integer()),
          fn: (input, ctx) async => .response('recorded'),
        );
      });

      test('keeps encrypted reasoning without storage', () async {
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          prompt:
              'I have 3 boxes with 17, 23 and 41 apples. Work out the total, '
              'then call recordTotal with {"total": <n>}.',
          toolNames: ['recordTotal'],
          config: OpenAIResponsesOptions(reasoningEffort: 'medium'),
        );
        expect(response.text, isNotEmpty);
        final second = recorder.calls[1].body;
        expect(second['store'], isFalse);
        final input = (second['input'] as List).cast<Map<String, dynamic>>();
        expect(input.map((i) => i['type']), contains('function_call_output'));
        final reasoning = input.where((i) => i['type'] == 'reasoning');
        expect(reasoning, isNotEmpty);
        for (final item in reasoning) {
          expect(item['encrypted_content'], isNotEmpty);
        }
      });

      test('toolChoice required ends', () async {
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          prompt: 'Call recordTotal with {"total": 81}, then say done.',
          toolNames: ['recordTotal'],
          toolChoice: .required,
          maxTurns: 3,
        );
        expect(response.error, isNull);
        expect(recorder.calls.map((c) => c.body['tool_choice']).toList(), [
          'required',
          'auto',
        ]);
      });
    });

    test('a reasoning summary turn replays with its phase', () async {
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'What is 17 * 23? Think, then answer with the number.',
        config: OpenAIResponsesOptions(
          reasoningEffort: 'low',
          reasoningSummary: 'auto',
        ),
      );
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [TextPart(text: 'Halve it.')],
          ),
        ],
        config: OpenAIResponsesOptions(reasoningEffort: 'low'),
      );
      expect(second.text, isNotEmpty);
      final replayed = (recorder.calls[1].body['input'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((i) => i['type'] == 'message');
      expect(replayed['phase'], 'final_answer');
    });

    test('an edited answer is what is sent', () async {
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'Name a colour. One word.',
      );
      final edited = Message(
        role: Role.model,
        metadata: first.message!.metadata,
        content: [
          for (final part in first.message!.content)
            part.isText
                ? TextPart(text: 'Turquoise', metadata: part.metadata)
                : part,
        ],
      );
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          first.messages.first,
          edited,
          Message(
            role: Role.user,
            content: [TextPart(text: 'Which colour did you name?')],
          ),
        ],
      );
      expect(second.text.toLowerCase(), contains('turquoise'));
      final replayed = (recorder.calls[1].body['input'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((i) => i['type'] == 'message');
      expect(jsonEncode(replayed['content']), contains('Turquoise'));
      expect(replayed['id'], startsWith('msg_'));
    });

    test('a stored history replays without storage', () async {
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'What is 12 * 12? Answer with the number.',
        config: OpenAIResponsesOptions(store: true, reasoningEffort: 'low'),
      );
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [TextPart(text: 'Add one.')],
          ),
        ],
        config: OpenAIResponsesOptions(reasoningEffort: 'low'),
      );
      expect(second.error, isNull);
      expect(second.text, contains('145'));
    });

    test('gpt-6-astra takes tools on responses, not on chat', () async {
      ai.defineTool(
        name: 'getWeather',
        description: 'Gets the weather in a city.',
        inputSchema: .map(.string(), .string()),
        fn: (input, ctx) async => .response('Sunny, 20C'),
      );
      final viaResponses = await ai.generate(
        model: openAI.responsesModel('gpt-6-astra'),
        prompt: 'What is the weather in Paris? Use the tool.',
        toolNames: ['getWeather'],
      );
      expect(viaResponses.text, isNotEmpty);
      final calls = recorder.calls.length;
      final viaChat = await ai.generate(
        model: openAI.model('gpt-6-astra'),
        prompt: 'What is the weather in Paris? Use the tool.',
        toolNames: ['getWeather'],
      );
      expect(viaChat.finishReason, FinishReason.failed);
      expect(recorder.calls, hasLength(calls));
    });

    test('web search, then a second turn that replays it', () async {
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt:
            'Search the web: what is the latest stable Dart SDK version? '
            'One short sentence.',
        config: OpenAIResponsesOptions(
          reasoningEffort: 'low',
          tools: [
            {'type': 'web_search'},
          ],
        ),
      );
      expect(first.error, isNull);
      final searches = first.message!.content.where(
        (p) => switch (p.custom?['openai']) {
          {'type': 'web_search_call'} => true,
          _ => false,
        },
      );
      expect(searches, isNotEmpty);
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [TextPart(text: 'Say that again in five words.')],
          ),
        ],
        config: OpenAIResponsesOptions(reasoningEffort: 'low'),
      );
      expect(second.error, isNull);
      final replayed = (recorder.calls[1].body['input'] as List)
          .cast<Map<String, dynamic>>()
          .map((i) => i['type']);
      expect(replayed, contains('web_search_call'));
    });

    for (final (kind, url, key, question, answer) in [
      (
        'an image',
        _bluePng,
        'image_url',
        'What colour is the scan?',
        contains('blue'),
      ),
      (
        'a PDF',
        _invoicePdf,
        'file_data',
        'What is the invoice total?',
        contains('4271'),
      ),
    ]) {
      test('the model reads $kind that a tool returned', () async {
        ai.defineTool(
          name: 'getScan',
          description: 'Returns the scanned document.',
          fn: (input, ctx) async => .response(
            'Scan attached.',
            parts: [MediaPart(media: Media(url: url))],
          ),
        );
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-6-luna'),
          prompt: 'Call getScan. $question Answer in a few words.',
          toolNames: ['getScan'],
          config: OpenAIResponsesOptions(reasoningEffort: 'low'),
        );
        expect(response.error, isNull);
        expect(response.text.toLowerCase().replaceAll(',', ''), answer);
        final input = (recorder.calls.last.body['input'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          input.lastWhere((item) => item['type'] == 'function_call_output'),
          containsPair(
            'output',
            'Scan attached.\n\n[1 media part(s) follow in the next message]',
          ),
        );
        expect(input.last, containsPair('role', 'user'));
        expect((input.last['content'] as List).last, containsPair(key, url));
      });
    }

    test('the model reads an image a tool returned in a stored loop', () async {
      ai.defineTool(
        name: 'getScan',
        description: 'Returns the scanned document.',
        fn: (input, ctx) async => .response(
          'Scan attached.',
          parts: [MediaPart(media: Media(url: _bluePng))],
        ),
      );
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-6-luna'),
        prompt: 'Call getScan. What colour is the scan? Answer in a few words.',
        toolNames: ['getScan'],
        config: OpenAIResponsesOptions(store: true, reasoningEffort: 'low'),
      );
      expect(response.error, isNull);
      expect(response.text.toLowerCase(), contains('blue'));
      final [turn1, turn2] = recorder.calls;
      expect(turn1.body.containsKey('previous_response_id'), isFalse);
      final call = response.messages.firstWhere(
        (m) => m.role == Role.model && m.content.any((p) => p.isToolRequest),
      );
      expect(
        turn2.body['previous_response_id'],
        (call.metadata!['openai'] as Map)['responseId'],
      );
      final input = (turn2.body['input'] as List).cast<Map<String, dynamic>>();
      expect(input.map((i) => i['type'] ?? i['role']), [
        'function_call_output',
        'user',
      ]);
      expect(
        (input.last['content'] as List).last,
        containsPair('image_url', _bluePng),
      );
    });

    test('previousResponseId threads a tool loop', () async {
      ai.defineTool(
        name: 'recordTotal',
        description: 'Records a total.',
        inputSchema: .map(.string(), .integer()),
        fn: (input, ctx) async => .response('recorded'),
      );
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'Remember the number 81.',
        config: OpenAIResponsesOptions(store: true),
      );
      final firstId =
          (first.message!.metadata!['openai'] as Map)['responseId'] as String;
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [
              TextPart(
                text:
                    'Call recordTotal with {"total": <the number>}, then say done.',
              ),
            ],
          ),
        ],
        toolNames: ['recordTotal'],
        config: OpenAIResponsesOptions(previousResponseId: firstId),
      );
      expect(second.error, isNull);
      final [_, turn1, turn2] = recorder.calls;
      expect(turn1.body['store'], isTrue);
      expect(turn1.body['previous_response_id'], firstId);
      expect(turn2.body['previous_response_id'], isNot(firstId));
      expect(
        (turn2.body['input'] as List).map((i) => (i as Map)['type']).toSet(),
        {'function_call_output'},
      );
    });

    final expensive = Platform.environment['OPENAI_EXPENSIVE_TESTS'] == null
        ? 'Set OPENAI_EXPENSIVE_TESTS to run'
        : null;

    Future<List<Map<String, dynamic>>> imageThenSecondTurn({
      bool? store,
    }) async {
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-mini'),
        prompt: 'Draw a small red square.',
        config: OpenAIResponsesOptions(
          store: store,
          tools: [
            {'type': 'image_generation', 'size': '1024x1024'},
          ],
        ),
      );
      expect(first.media, isNotNull);
      final second = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-mini'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [TextPart(text: 'What colour was it?')],
          ),
        ],
      );
      expect(second.error, isNull);
      return (recorder.calls[1].body['input'] as List)
          .cast<Map<String, dynamic>>();
    }

    test('an unstored image is not sent on the second turn', () async {
      final input = await imageThenSecondTurn();
      expect(
        input.map((i) => i['type']),
        isNot(contains('image_generation_call')),
      );
    }, skip: expensive);

    test('a stored image is sent on the second turn with its id', () async {
      final input = await imageThenSecondTurn(store: true);
      final image = input.singleWhere(
        (i) => i['type'] == 'image_generation_call',
      );
      expect(image['id'], isA<String>());
    }, skip: expensive);
  }, skip: skip);
}
