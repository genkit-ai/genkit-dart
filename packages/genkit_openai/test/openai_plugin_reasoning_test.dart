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

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Answers chat completions with an optional reasoning payload, recording the
/// request bodies the plugin sent.
MockClient reasoningClient(
  List<Map<String, dynamic>> capturedBodies, {
  String? reasoningContent,
  String? reasoning,
  List<Map<String, dynamic>>? reasoningDetails,
  List<String>? sseFrames,
}) {
  return MockClient((request) async {
    if (!request.url.path.endsWith('/chat/completions')) {
      return http.Response('not found', 404);
    }
    capturedBodies.add(
      (jsonDecode(request.body) as Map).cast<String, dynamic>(),
    );

    if (sseFrames != null) {
      final body = sseFrames.map((f) => 'data: $f\n\n').join();
      return http.Response(
        '${body}data: [DONE]\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }

    return http.Response(
      jsonEncode({
        'id': 'chatcmpl-test',
        'object': 'chat.completion',
        'created': 0,
        'model': 'gpt-5.6-sol',
        'choices': [
          {
            'index': 0,
            'message': {
              'role': 'assistant',
              'content': 'the answer',
              'reasoning_content': ?reasoningContent,
              'reasoning': ?reasoning,
              'reasoning_details': ?reasoningDetails,
            },
            'finish_reason': 'stop',
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

/// Matches the failed response `generate()` returns for a request error.
///
/// The action layer still throws; `ai.generate()` reports the failure on the
/// response instead (see #413), so a rejected `reasoningEffort` lands here.
Matcher failsWith(StatusCode status, {String? message}) => isA<GenerateResult>()
    .having((r) => r.finishReason, 'finishReason', FinishReason.failed)
    .having((r) => r.error?.status, 'error.status', status.wireName)
    .having(
      (r) => r.error?.message ?? '',
      'error.message',
      message == null ? anything : contains(message),
    );

/// The reasoning text a response carries, or null when it carries none.
String? reasoningOf(GenerateResult<dynamic> response) => response
    .message
    ?.content
    .firstWhere((p) => p.isReasoning, orElse: () => TextPart(text: ''))
    .reasoning;

Genkit genkitWith(
  http.Client client, {
  String? baseUrl,
  List<CustomModelDefinition> models = const [],
}) {
  final ai = Genkit(
    plugins: [
      openAI(
        apiKey: 'test-key',
        baseUrl: baseUrl,
        httpClient: client,
        models: models,
      ),
    ],
  );
  addTearDown(ai.shutdown);
  return ai;
}

void main() {
  group('reasoning effort on the wire', () {
    test('reaches the request for a reasoning model', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('gpt-5.6-sol'),
        prompt: 'think',
        config: OpenAIChatOptions(reasoningEffort: 'high'),
      );

      expect(captured.single['reasoning_effort'], 'high');
    });

    test('reaches the request for the GPT-5 family', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('gpt-5-mini'),
        prompt: 'think',
        config: OpenAIChatOptions(reasoningEffort: 'minimal'),
      );

      expect(captured.single['reasoning_effort'], 'minimal');
    });

    test('every level the API knows is sendable', () async {
      // The vocabulary moves per model generation, so the plugin forwards it
      // rather than judging it - `none` arrived with GPT-5.1, `xhigh` later.
      for (final effort in ['none', 'low', 'medium', 'high', 'xhigh', 'max']) {
        final captured = <Map<String, dynamic>>[];
        await genkitWith(reasoningClient(captured)).generate(
          model: openAI.model('gpt-5.6-sol'),
          prompt: 'think',
          config: OpenAIChatOptions(reasoningEffort: effort),
        );

        expect(captured.single['reasoning_effort'], effort);
      }
    });

    test('is omitted when unset', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(
        reasoningClient(captured),
      ).generate(model: openAI.model('gpt-5.6-sol'), prompt: 'hi');

      expect(captured.single, isNot(contains('reasoning_effort')));
      expect(captured.single, isNot(contains('verbosity')));
    });

    test('verbosity reaches the request', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('gpt-5'),
        prompt: 'hi',
        config: OpenAIChatOptions(verbosity: 'low'),
      );

      expect(captured.single['verbosity'], 'low');
    });
  });

  group('reasoning effort validation', () {
    test('a model that does not reason is named, not the parameter', () async {
      final captured = <Map<String, dynamic>>[];

      await expectLater(
        genkitWith(reasoningClient(captured)).generate(
          model: openAI.model('gpt-4o'),
          prompt: 'hi',
          config: OpenAIChatOptions(reasoningEffort: 'high'),
        ),
        completion(failsWith(StatusCode.invalidArgument, message: 'gpt-4o')),
      );
      expect(captured, isEmpty, reason: 'rejected before any request');
    });

    test('a shut-down model is left to OpenAI to judge', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('o1-mini'),
        prompt: 'hi',
        config: OpenAIChatOptions(reasoningEffort: 'low'),
      );

      expect(captured.single['reasoning_effort'], 'low');
    });

    test('an uncurated model is left to OpenAI to judge', () async {
      final captured = <Map<String, dynamic>>[];
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('o7-preview'),
        prompt: 'hi',
        config: OpenAIChatOptions(reasoningEffort: 'max'),
      );

      expect(captured.single['reasoning_effort'], 'max');
    });

    test('version is the model judged, not the action id', () async {
      // `version` overrides the model that answers, so it is the one the
      // catalog has to be asked about - both ways round.
      final captured = <Map<String, dynamic>>[];

      await expectLater(
        genkitWith(reasoningClient(captured)).generate(
          model: openAI.model('gpt-5.6-sol'),
          prompt: 'hi',
          config: OpenAIChatOptions(version: 'gpt-4o', reasoningEffort: 'high'),
        ),
        completion(failsWith(StatusCode.invalidArgument, message: 'gpt-4o')),
      );
      expect(captured, isEmpty);

      // And the reverse: a reasoning `version` behind a non-reasoning action
      // is allowed through, because that is the model that will answer.
      await genkitWith(reasoningClient(captured)).generate(
        model: openAI.model('gpt-4o'),
        prompt: 'hi',
        config: OpenAIChatOptions(
          version: 'gpt-5.6-sol',
          reasoningEffort: 'high',
        ),
      );

      expect(captured.single['model'], 'gpt-5.6-sol');
      expect(captured.single['reasoning_effort'], 'high');
    });

    test('a compat host judges its own models', () async {
      // gpt-4o behind a gateway may be a fine-tune or a rename; the catalog
      // describes OpenAI's deployment, not that host's.
      final captured = <Map<String, dynamic>>[];
      await genkitWith(
        reasoningClient(captured),
        baseUrl: 'https://openrouter.ai/api/v1',
      ).generate(
        model: openAI.model('gpt-4o'),
        prompt: 'hi',
        config: OpenAIChatOptions(reasoningEffort: 'high'),
      );

      expect(captured.single['reasoning_effort'], 'high');
    });

    test('none is refused like any other level', () async {
      // It was exempt for a while, so that DeepSeek's non-thinking alias could
      // be named explicitly. OpenAI takes it nowhere: `gpt-4o` answers
      // "Unrecognized request argument supplied: reasoning_effort", and even
      // `o4-mini` answers "does not support 'none' with this model".
      await expectLater(
        genkitWith(reasoningClient([])).generate(
          model: openAI.model('gpt-4o'),
          prompt: 'hi',
          config: OpenAIChatOptions(reasoningEffort: 'none'),
        ),
        completion(failsWith(StatusCode.invalidArgument, message: 'gpt-4o')),
      );
    });

    test('a registered model outranks the catalog', () async {
      // `models:` is how a name is corrected, so declaring `gpt-4o` says more
      // about what it accepts here than the curated entry does.
      final captured = <Map<String, dynamic>>[];
      await genkitWith(
        reasoningClient(captured),
        models: [
          CustomModelDefinition(
            name: 'gpt-4o',
            info: ModelInfo(label: 'A reasoning gpt-4o'),
          ),
        ],
      ).generate(
        model: openAI.model('gpt-4o'),
        prompt: 'hi',
        config: OpenAIChatOptions(reasoningEffort: 'high'),
      );

      expect(captured.single['reasoning_effort'], 'high');
    });

    test('the level is judged before the model', () async {
      // Both halves are wrong here. The level is the half a caller can fix
      // without knowing which models reason, so it is the one named.
      await expectLater(
        genkitWith(reasoningClient([])).generate(
          model: openAI.model('gpt-4o'),
          prompt: 'hi',
          config: OpenAIChatOptions(reasoningEffort: 'extreme'),
        ),
        completion(
          failsWith(StatusCode.invalidArgument, message: 'Known levels'),
        ),
      );
    });

    test('a dated snapshot is named as the caller spelled it', () async {
      // The curated alias is how the catalog was consulted, not what the
      // caller set or what OpenAI will answer for.
      await expectLater(
        genkitWith(reasoningClient([])).generate(
          model: openAI.model('gpt-4o'),
          prompt: 'hi',
          config: OpenAIChatOptions(
            version: 'gpt-4o-2024-11-20',
            reasoningEffort: 'high',
          ),
        ),
        completion(
          failsWith(StatusCode.invalidArgument, message: 'gpt-4o-2024-11-20'),
        ),
      );
    });

    test('OpenAI\'s own URL is OpenAI, not a compat host', () async {
      // Both spellings dial the same host, so naming it explicitly must not
      // switch the catalog off.
      await expectLater(
        genkitWith(
          reasoningClient([]),
          baseUrl: 'https://api.openai.com/v1',
        ).generate(
          model: openAI.model('gpt-4o'),
          prompt: 'hi',
          config: OpenAIChatOptions(reasoningEffort: 'high'),
        ),
        completion(failsWith(StatusCode.invalidArgument, message: 'gpt-4o')),
      );
    });

    test('an unknown level is the caller\'s mistake', () async {
      await expectLater(
        genkitWith(reasoningClient([])).generate(
          model: openAI.model('gpt-5.6-sol'),
          prompt: 'hi',
          config: OpenAIChatOptions(reasoningEffort: 'extreme'),
        ),
        completion(
          failsWith(StatusCode.invalidArgument, message: 'Known levels'),
        ),
      );
    });
  });

  group('reasoning in the response', () {
    test('reasoning_content becomes a ReasoningPart', () async {
      final response = await genkitWith(
        reasoningClient([], reasoningContent: 'step one, step two'),
      ).generate(model: openAI.model('deepseek-reasoner'), prompt: 'hi');

      expect(reasoningOf(response), 'step one, step two');
      expect(response.text, 'the answer');
    });

    test('reasoning is read too, for the gateways that use it', () async {
      final response = await genkitWith(
        reasoningClient([], reasoning: 'thinking out loud'),
      ).generate(model: openAI.model('some-router-model'), prompt: 'hi');

      expect(reasoningOf(response), 'thinking out loud');
    });

    test('reasoning leads the content, ahead of the answer', () async {
      final response = await genkitWith(
        reasoningClient([], reasoningContent: 'because'),
      ).generate(model: openAI.model('deepseek-reasoner'), prompt: 'hi');

      expect(response.message!.content.first.isReasoning, isTrue);
      expect(response.message!.content.last.isText, isTrue);
    });

    test('a response without reasoning carries no ReasoningPart', () async {
      final response = await genkitWith(
        reasoningClient([]),
      ).generate(model: openAI.model('gpt-4o'), prompt: 'hi');

      expect(response.message!.content.any((p) => p.isReasoning), isFalse);
    });

    test('reasoning_details is read when it is all a gateway sends', () async {
      final response = await genkitWith(
        reasoningClient(
          [],
          reasoningDetails: [
            {'type': 'reasoning.text', 'text': 'first, '},
            {'type': 'reasoning.text', 'text': 'then second'},
          ],
        ),
      ).generate(model: openAI.model('gpt-5.6-sol'), prompt: 'think');

      // Entries are slices of one trace, so they are joined, not picked
      // between.
      expect(reasoningOf(response), 'first, then second');
    });

    test('encrypted reasoning details are skipped', () async {
      final response = await genkitWith(
        reasoningClient(
          [],
          reasoningDetails: [
            {'type': 'reasoning.encrypted', 'data': 'AQIDBA=='},
            {'type': 'reasoning.summary', 'summary': 'weighed both options'},
          ],
        ),
      ).generate(model: openAI.model('gpt-5.6-sol'), prompt: 'think');

      // A ReasoningPart is meant to be read, and the payload is base64 only
      // the provider can open.
      expect(reasoningOf(response), 'weighed both options');
    });

    test('a signed gateway entry is read as plain text, as before', () async {
      // Signatures are only kept, and signature-only entries only turned into
      // parts, for a provider that replays its reasoning (Mistral). Anything
      // else reads reasoning_details exactly as it always has.
      final response = await genkitWith(
        reasoningClient(
          [],
          reasoningDetails: [
            {'type': 'reasoning.text', 'text': 'weighed it', 'signature': 's1'},
            {'type': 'reasoning.text', 'text': '', 'signature': 's2'},
          ],
        ),
        baseUrl: 'https://openrouter.ai/api/v1',
      ).generate(model: openAI.model('openrouter/some-reasoner'), prompt: 'hi');

      final reasoning = response.message!.content.where((p) => p.isReasoning);
      expect(reasoning.single.reasoning, 'weighed it');
      expect(reasoning.single.metadata, isNull);
    });

    test('a signature-only gateway entry produces no part', () async {
      final response = await genkitWith(
        reasoningClient(
          [],
          reasoningDetails: [
            {'type': 'reasoning.text', 'text': '', 'signature': 's1'},
          ],
        ),
        baseUrl: 'https://openrouter.ai/api/v1',
      ).generate(model: openAI.model('openrouter/some-reasoner'), prompt: 'hi');

      expect(response.message!.content.any((p) => p.isReasoning), isFalse);
      expect(response.text, 'the answer');
    });
  });

  group('reasoning while streaming', () {
    test('deltas are forwarded as they arrive', () async {
      final frames = [
        jsonEncode({
          'id': 'c',
          'object': 'chat.completion.chunk',
          'created': 0,
          'model': 'deepseek-reasoner',
          'choices': [
            {
              'index': 0,
              'delta': {'reasoning_content': 'first thought'},
            },
          ],
        }),
        jsonEncode({
          'id': 'c',
          'object': 'chat.completion.chunk',
          'created': 0,
          'model': 'deepseek-reasoner',
          'choices': [
            {
              'index': 0,
              'delta': {'content': 'the answer'},
              'finish_reason': 'stop',
            },
          ],
        }),
      ];

      final chunks = <List<Part>>[];
      final stream = genkitWith(
        reasoningClient([], sseFrames: frames),
      ).generateStream(model: openAI.model('deepseek-reasoner'), prompt: 'hi');
      await for (final chunk in stream) {
        chunks.add(chunk.content);
      }
      final response = await stream.onResult;

      // The thought arrives before the answer, not bundled in after it.
      expect(chunks.first.first.isReasoning, isTrue);
      expect(chunks.first.first.reasoning, 'first thought');
      expect(chunks.last.first.isText, isTrue);
      expect(reasoningOf(response), 'first thought');
      expect(response.text, 'the answer');
    });

    test('a reasoning_details delta streams too', () async {
      final frames = [
        jsonEncode({
          'id': 'c',
          'object': 'chat.completion.chunk',
          'created': 0,
          'model': 'openrouter/some-reasoner',
          'choices': [
            {
              'index': 0,
              'delta': {
                'reasoning_details': [
                  {'type': 'reasoning.text', 'text': 'thinking aloud'},
                ],
              },
            },
          ],
        }),
        jsonEncode({
          'id': 'c',
          'object': 'chat.completion.chunk',
          'created': 0,
          'model': 'openrouter/some-reasoner',
          'choices': [
            {
              'index': 0,
              'delta': {'content': 'the answer'},
              'finish_reason': 'stop',
            },
          ],
        }),
      ];

      final chunks = <List<Part>>[];
      final stream =
          genkitWith(
            reasoningClient([], sseFrames: frames),
            baseUrl: 'https://openrouter.ai/api/v1',
          ).generateStream(
            model: openAI.model('openrouter/some-reasoner'),
            prompt: 'hi',
          );
      await for (final chunk in stream) {
        chunks.add(chunk.content);
      }

      expect(chunks.first.first.isReasoning, isTrue);
      expect(chunks.first.first.reasoning, 'thinking aloud');
    });

    test('a signature-only gateway delta streams nothing', () async {
      Map<String, dynamic> frame(Map<String, dynamic> delta, [String? end]) => {
        'id': 'c',
        'object': 'chat.completion.chunk',
        'created': 0,
        'model': 'openrouter/some-reasoner',
        'choices': [
          {'index': 0, 'delta': delta, 'finish_reason': end},
        ],
      };
      final frames = [
        jsonEncode(
          frame({
            'reasoning_details': [
              {'type': 'reasoning.text', 'text': '', 'signature': 's1'},
            ],
          }),
        ),
        jsonEncode(frame({'content': 'the answer'}, 'stop')),
      ];

      final chunks = <List<Part>>[];
      final stream =
          genkitWith(
            reasoningClient([], sseFrames: frames),
            baseUrl: 'https://openrouter.ai/api/v1',
          ).generateStream(
            model: openAI.model('openrouter/some-reasoner'),
            prompt: 'hi',
          );
      await for (final chunk in stream) {
        chunks.add(chunk.content);
      }
      final response = await stream.onResult;

      expect(chunks.expand((c) => c).any((p) => p.isReasoning), isFalse);
      expect(response.message!.content.any((p) => p.isReasoning), isFalse);
    });
  });
}
