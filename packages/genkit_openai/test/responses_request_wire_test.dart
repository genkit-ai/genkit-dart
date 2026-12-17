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

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:logging/logging.dart';
import 'package:schemantic/schemantic.dart';
import 'package:test/test.dart';

import 'responses_wire_client.dart';

void main() {
  late List<WireCall> calls;
  late Genkit ai;

  setUp(() {
    calls = [];
    ai = Genkit(
      isDevEnv: false,
      plugins: [openAI(apiKey: 'test-key', httpClient: responsesWire(calls))],
    );
    addTearDown(ai.shutdown);
  });

  Future<Map<String, dynamic>> bodyFor({
    String model = 'gpt-5.4-nano',
    String? prompt = 'hi',
    List<Message>? messages,
    OpenAIResponsesOptions? config,
    SchemanticType<Object?>? outputSchema,
    String? outputFormat,
  }) async {
    // The canned reply is not JSON, so a JSON request fails after the call;
    // only what went on the wire is under test.
    await ai.generate(
      model: openAI.responsesModel(model),
      prompt: prompt,
      messages: messages,
      config: config,
      outputSchema: outputSchema,
      outputFormat: outputFormat,
    );
    return calls.single.body;
  }

  group('request body', () {
    test('a plain prompt', () async {
      expect(await bodyFor(), {
        'model': 'gpt-5.4-nano',
        'store': false,
        'input': [
          {
            'role': 'user',
            'content': [
              {'type': 'input_text', 'text': 'hi'},
            ],
          },
        ],
      });
    });

    test('a non-reasoning model is sent no reasoning keys', () async {
      for (final model in ['gpt-4o-mini', 'gpt-4.1-mini']) {
        calls.clear();
        final body = await bodyFor(model: model);
        expect(body.keys, {'model', 'store', 'input'}, reason: model);
      }
    });

    test('store is sent as set', () async {
      final body = await bodyFor(config: OpenAIResponsesOptions(store: true));
      expect(body['store'], isTrue);
    });

    test('maps the sampling and reasoning keys', () async {
      final body = await bodyFor(
        config: OpenAIResponsesOptions(
          maxTokens: 64,
          temperature: 0,
          topP: 0,
          user: 'u-1',
          reasoningEffort: 'low',
          reasoningSummary: 'auto',
          verbosity: 'high',
          strict: true,
          timeout: 5000,
        ),
      );
      expect(body['max_output_tokens'], 64);
      expect(body['temperature'], 0);
      expect(body['top_p'], 0);
      expect(body['user'], 'u-1');
      expect(body['reasoning'], {'effort': 'low', 'summary': 'auto'});
      expect(body['text'], {'verbosity': 'high'});
      for (final key in ['strict', 'timeout', 'transport']) {
        expect(body, isNot(contains(key)), reason: key);
      }
    });

    test('drops the Chat Completions sampling keys', () async {
      final body = await ai.generate(
        model: modelRef<Map<String, dynamic>>('openai/o3-pro'),
        prompt: 'hi',
        config: {
          'stop': ['x'],
          'presencePenalty': 1.0,
          'frequencyPenalty': 1.0,
          'seed': 1,
        },
      );
      expect(body.error, isNull);
      expect(calls.single.body.keys, {'model', 'store', 'input'});
    });

    group('warns about Chat Completions-only options', () {
      late List<String> warnings;

      setUp(() {
        warnings = [];
        final sub = Logger.root.onRecord
            .where((r) => r.level == Level.WARNING)
            .listen((r) => warnings.add(r.message));
        addTearDown(sub.cancel);
      });

      Future<Map<String, dynamic>> generate(
        Map<String, dynamic> config, {
        String model = 'o3-pro',
      }) async {
        final response = await ai.generate(
          model: modelRef<Map<String, dynamic>>('openai/$model'),
          prompt: 'hi',
          config: config,
        );
        expect(response.error, isNull);
        return calls.single.body;
      }

      test('once, naming every key', () async {
        final response = await ai.generate(
          model: openAI.model('o3-pro'),
          prompt: 'hi',
          config: OpenAIChatOptions(
            stop: ['END'],
            presencePenalty: 0.5,
            frequencyPenalty: 0.5,
            seed: 7,
            temperature: 1,
          ),
        );
        expect(response.error, isNull);
        expect(calls.single.body.keys, {
          'model',
          'store',
          'input',
          'temperature',
        });
        expect(
          warnings.single,
          contains('stop, presencePenalty, frequencyPenalty, seed'),
        );
      });

      for (final (key, wireKey, value) in [
        ('stop', 'stop', ['END']),
        ('stop', 'stop', <String>[]),
        ('presencePenalty', 'presence_penalty', 0.0),
        ('frequencyPenalty', 'frequency_penalty', 0.0),
        ('seed', 'seed', 0),
      ]) {
        test('for $key: $value', () async {
          expect(await generate({key: value}), isNot(contains(wireKey)));
          expect(warnings.single, contains(key));
        });

        test(
          'not for $key: $value on chat_completions, which sends it',
          () async {
            final body = await generate({key: value}, model: 'gpt-5.4-nano');
            expect(body[wireKey], value);
            expect(warnings, isEmpty);
          },
        );
      }

      test('not when they are null or absent', () async {
        await generate({
          'stop': null,
          'presencePenalty': null,
          'frequencyPenalty': null,
          'seed': null,
          'temperature': 1,
        });
        expect(warnings, isEmpty);
      });
    });

    test('leading system messages become instructions', () async {
      final body = await bodyFor(
        prompt: null,
        messages: [
          Message(
            role: Role.system,
            content: [TextPart(text: 'Be brief.')],
          ),
          Message(
            role: Role.system,
            content: [TextPart(text: 'Be kind.')],
          ),
          Message(
            role: Role.user,
            content: [TextPart(text: 'hi')],
          ),
          Message(
            role: Role.system,
            content: [TextPart(text: 'Later.')],
          ),
        ],
      );
      expect(body['instructions'], 'Be brief.\n\nBe kind.');
      expect((body['input'] as List).last, {
        'role': 'developer',
        'content': 'Later.',
      });
    });

    for (final (position, leading) in [('leading', true), ('later', false)]) {
      test('a $position system message with media is refused', () async {
        final user = Message(
          role: Role.user,
          content: [TextPart(text: 'hi')],
        );
        final system = Message(
          role: Role.system,
          content: [
            TextPart(text: 'Match this style.'),
            MediaPart(media: Media(url: 'https://example.com/style.png')),
          ],
        );
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: leading ? [system, user] : [user, system],
        );
        expect(
          response,
          failedWith(StatusCode.invalidArgument, contains('System messages')),
        );
        expect(calls, isEmpty);
      });
    }

    test('a {{section}} placeholder in a prompt is not sent', () async {
      final prompt = ai.definePrompt(
        name: 'sections',
        model: openAI.responsesModel('gpt-5.4-nano'),
        config: {'transport': 'responses'},
        system: 'Be brief. {{section "output"}}',
        prompt: 'hi {{section "extra"}}',
      );
      final response = await prompt({});
      expect(response.error, isNull);
      expect(calls.single.body['instructions'], contains('Be brief.'));
      final [message] = calls.single.body['input'] as List;
      expect((message as Map)['content'], [
        {'type': 'input_text', 'text': startsWith('hi')},
      ]);
    });

    test('a data part that is not an object is replayed as JSON', () async {
      final body = await bodyFor(
        prompt: null,
        messages: [
          Message.fromJson({
            'role': 'model',
            'content': [
              {'data': 3},
              {
                'data': [1, 2],
              },
            ],
          }),
          Message(
            role: Role.user,
            content: [TextPart(text: 'bye')],
          ),
        ],
      );
      expect((body['input'] as List).first, {
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': '3'},
          {'type': 'output_text', 'text': '[1,2]'},
        ],
      });
    });

    test('model text is replayed as assistant output text', () async {
      final body = await bodyFor(
        prompt: null,
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: 'hi')],
          ),
          Message(
            role: Role.model,
            content: [
              ReasoningPart(reasoning: 'thinking'),
              TextPart(text: 'hello'),
              TextPart(text: 'again'),
            ],
          ),
          Message(
            role: Role.user,
            content: [TextPart(text: 'bye')],
          ),
        ],
      );
      expect((body['input'] as List)[1], {
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': 'hello'},
          {'type': 'output_text', 'text': 'again'},
        ],
      });
    });

    for (final key in ['stream', 'background']) {
      test('$key in config is refused', () async {
        final response = await ai.generate(
          model: modelRef<Map<String, dynamic>>('openai/o3-pro'),
          prompt: 'hi',
          config: {key: true},
        );
        expect(response, failedWith(StatusCode.invalidArgument, contains(key)));
        expect(calls, isEmpty);
      });
    }

    test('an unknown reasoningSummary is refused', () async {
      final response = await ai.generate(
        model: modelRef<Map<String, dynamic>>('openai/o3-pro'),
        prompt: 'hi',
        config: {'reasoningSummary': 'long'},
      );
      expect(response, failedWith(StatusCode.invalidArgument));
    });

    test('a reasoningEffort on a model that does not reason is refused', () {
      expect(
        ai.generate(
          model: openAI.responsesModel('gpt-4o'),
          prompt: 'hi',
          config: OpenAIResponsesOptions(reasoningEffort: 'low'),
        ),
        completion(failedWith(StatusCode.invalidArgument, contains('gpt-4o'))),
      );
    });
  });

  test('an item id is sent once, though an edit splits its item', () async {
    final envelope = {
      'openai': {
        'item': {
          'id': 'msg_1',
          'type': 'message',
          'role': 'assistant',
          'content': [
            {'type': 'output_text'},
          ],
        },
      },
    };
    final body = await bodyFor(
      prompt: null,
      messages: [
        Message(
          role: Role.user,
          content: [TextPart(text: 'hi')],
        ),
        Message(
          role: Role.model,
          content: [
            TextPart(text: 'a', metadata: envelope),
            ToolRequestPart(
              toolRequest: ToolRequest(ref: 'call_1', name: 't', input: {}),
            ),
            TextPart(text: 'b', metadata: envelope),
          ],
        ),
        Message(
          role: Role.user,
          content: [TextPart(text: 'more')],
        ),
      ],
    );
    final ids = [for (final item in body['input'] as List) (item as Map)['id']];
    expect(ids, [null, 'msg_1', null, null, null]);
    expect(((body['input'] as List)[3] as Map)['type'], 'message');
  });

  group('text.format', () {
    test('an object schema goes as non-strict json_schema', () async {
      final body = await bodyFor(
        outputSchema: .map(.string(), .integer()),
        outputFormat: 'json',
      );
      final format = (body['text'] as Map)['format'] as Map;
      expect(format['type'], 'json_schema');
      expect(format['name'], 'output');
      expect(format['strict'], isFalse);
      expect((format['schema'] as Map)['type'], 'object');
    });

    test('strict is sent inside the format', () async {
      final body = await bodyFor(
        outputSchema: .map(.string(), .integer()),
        config: OpenAIResponsesOptions(strict: true),
      );
      expect(((body['text'] as Map)['format'] as Map)['strict'], isTrue);
      expect(body, isNot(contains('strict')));
    });

    test('a scalar root is wrapped and the reply unwrapped', () async {
      calls = [];
      final ai = Genkit(
        isDevEnv: false,
        plugins: [
          openAI(
            apiKey: 'test-key',
            httpClient: responsesWire(
              calls,
              reply: (_) => responseJson(output: [messageItem('{"value":5}')]),
            ),
          ),
        ],
      );
      addTearDown(ai.shutdown);
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'five',
        outputSchema: .integer(),
      );
      final format =
          ((calls.single.body['text'] as Map)['format'] as Map)['schema']
              as Map;
      expect(format['type'], 'object');
      expect((format['properties'] as Map)['value'], {'type': 'integer'});
      expect(response.output, 5);
    });

    test(r'a recursive schema keeps its $defs', () async {
      const node = {
        'type': 'object',
        'properties': {
          'children': {
            'type': 'array',
            'items': {r'$ref': r'#/$defs/Node'},
          },
        },
      };
      final body = await bodyFor(
        outputSchema: SchemanticType.from(
          jsonSchema: {
            r'$ref': r'#/$defs/Node',
            r'$defs': {'Node': node},
          },
          parse: (json) => json,
        ),
        outputFormat: 'json',
      );
      final schema = ((body['text'] as Map)['format'] as Map)['schema'] as Map;
      expect(schema['properties'], node['properties']);
      expect(schema[r'$defs'], {'Node': node});
    });

    test('JSON without a schema is json_object', () async {
      final body = await bodyFor(outputFormat: 'json');
      expect((body['text'] as Map)['format'], {'type': 'json_object'});
    });

    test('text is text', () async {
      final body = await bodyFor(outputFormat: 'text');
      expect((body['text'] as Map)['format'], {'type': 'text'});
    });

    test('jsonMode is json_object', () async {
      final body = await bodyFor(
        config: OpenAIResponsesOptions(jsonMode: true),
      );
      expect((body['text'] as Map)['format'], {'type': 'json_object'});
    });
  });

  group('user media', () {
    Future<List<dynamic>> contentFor(Media media) async {
      final body = await bodyFor(
        prompt: null,
        messages: [
          Message(
            role: Role.user,
            content: [MediaPart(media: media)],
          ),
        ],
        config: OpenAIResponsesOptions(visualDetailLevel: 'low'),
      );
      return ((body['input'] as List).single as Map)['content'] as List;
    }

    test('an image URL', () async {
      expect(await contentFor(Media(url: 'https://x.test/a.png')), [
        {
          'type': 'input_image',
          'image_url': 'https://x.test/a.png',
          'detail': 'low',
        },
      ]);
    });

    test('an inline PDF', () async {
      const url = 'data:application/pdf;base64,JVBERi0=';
      expect(await contentFor(Media(url: url)), [
        {'type': 'input_file', 'filename': 'document.pdf', 'file_data': url},
      ]);
    });

    test('a remote PDF', () async {
      expect(
        await contentFor(
          Media(url: 'https://x.test/a.pdf', contentType: 'application/pdf'),
        ),
        [
          {'type': 'input_file', 'file_url': 'https://x.test/a.pdf'},
        ],
      );
    });

    test('a data URL without base64 is refused', () async {
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          Message(
            role: Role.user,
            content: [MediaPart(media: Media(url: 'data:text/plain,hi'))],
          ),
        ],
      );
      expect(response, failedWith(StatusCode.invalidArgument));
    });

    for (final (label, media) in [
      ('an audio data URL', Media(url: 'data:audio/wav;base64,UklGRg==')),
      (
        'a remote video URL',
        Media(url: 'https://x.test/a.mp4', contentType: 'video/mp4'),
      ),
      (
        'audio with MIME parameters',
        Media(
          url: 'https://x.test/a.ogg',
          contentType: 'Audio/Ogg; codecs=opus',
        ),
      ),
    ]) {
      test('$label is refused before sending', () async {
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [
            Message(
              role: Role.user,
              content: [MediaPart(media: media)],
            ),
          ],
        );
        expect(response, failedWith(StatusCode.invalidArgument));
        expect(calls, isEmpty);
      });
    }
  });
}
