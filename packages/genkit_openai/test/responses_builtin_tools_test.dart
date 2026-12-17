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
import 'package:genkit_openai/src/responses_items.dart';
import 'package:genkit_openai/src/responses_response.dart';
import 'package:logging/logging.dart';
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
    ai.defineTool(
      name: 'lookup',
      description: 'Looks up a thing',
      fn: (input, ctx) async => .response('found'),
    );
  });

  Future<GenerateResult<Object?>> generate(
    Map<String, dynamic> config, {
    List<String>? toolNames,
    ToolChoice? toolChoice,
  }) => ai.generate(
    model: modelRef<Map<String, dynamic>>('openai/gpt-5.4-nano'),
    prompt: 'hi',
    toolNames: toolNames,
    toolChoice: toolChoice,
    config: {'transport': 'responses', ...config},
  );

  group('built-in tools', () {
    test('go after Genkit tools, exactly as given', () async {
      final search = {
        'type': 'web_search',
        'filters': {
          'allowed_domains': ['dart.dev'],
        },
        'future_option': true,
      };
      await generate(
        {
          'tools': [search],
        },
        toolNames: ['lookup'],
      );
      final tools = calls.single.body['tools'] as List;
      expect((tools.first as Map)['name'], 'lookup');
      expect(tools.last, search);
    });

    test('null is not sent and not refused', () async {
      final response = await generate({'tools': null});
      expect(response.text, isNotEmpty);
      expect(calls.single.body, isNot(contains('tools')));
    });

    test('count as tools for tool_choice', () async {
      await generate({
        'tools': [
          {'type': 'web_search'},
        ],
      }, toolChoice: .required);
      expect(calls.single.body['tool_choice'], 'required');
    });

    test('are typed on OpenAIResponsesOptions', () async {
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        config: OpenAIResponsesOptions(
          tools: [
            {'type': 'image_generation'},
          ],
        ),
      );
      expect(calls.single.body['tools'], [
        {'type': 'image_generation'},
      ]);
    });

    test('a function entry is refused', () async {
      final response = await generate({
        'tools': [
          {'type': 'function', 'name': 'f'},
        ],
      });
      expect(
        response,
        failedWith(StatusCode.invalidArgument, contains('Genkit tools')),
      );
      expect(calls, isEmpty);
    });

    test('a tool the app would run is refused', () async {
      for (final type in [
        'function',
        'custom',
        'computer',
        'computer_use_preview',
        'local_shell',
        'shell',
        'apply_patch',
      ]) {
        final response = await generate({
          'tools': [
            {'type': type, 'name': 'x'},
          ],
        });
        expect(response, failedWith(StatusCode.invalidArgument), reason: type);
      }
      expect(calls, isEmpty);
    });

    test('a tool the app would execute is refused', () async {
      for (final type in ['tool_search', 'future_tool']) {
        final response = await generate({
          'tools': [
            {'type': type, 'execution': 'client'},
          ],
        });
        expect(
          response,
          failedWith(StatusCode.invalidArgument, contains(type)),
          reason: type,
        );
      }
      expect(calls, isEmpty);
    });

    test('a tool search OpenAI executes is sent', () async {
      final tools = [
        {'type': 'tool_search'},
        {'type': 'tool_search', 'execution': 'server'},
      ];
      final response = await generate({'tools': tools});
      expect(response.text, 'ok');
      expect(calls.single.body['tools'], tools);
    });

    test(
      'an mcp server is refused unless it never asks for approval',
      () async {
        for (final approval in [
          null,
          'always',
          {
            'never': {
              'tool_names': ['x'],
            },
          },
        ]) {
          final response = await generate({
            'tools': [
              {
                'type': 'mcp',
                'server_label': 'x',
                'server_url': 'https://x.test/mcp',
                'require_approval': ?approval,
              },
            ],
          });
          expect(
            response,
            failedWith(
              StatusCode.invalidArgument,
              contains('require_approval: "never"'),
            ),
            reason: '$approval',
          );
        }
        expect(calls, isEmpty);
      },
    );

    test('an mcp server that never asks for approval is sent', () async {
      final mcp = {
        'type': 'mcp',
        'server_label': 'x',
        'server_url': 'https://x.test/mcp',
        'require_approval': 'never',
      };
      await generate({
        'tools': [mcp],
      });
      expect(calls.single.body['tools'], [mcp]);
    });

    test('an entry without a type is refused', () async {
      for (final tools in [
        ['web_search'],
        [
          {'name': 'x'},
        ],
        'web_search',
        [const Duration(seconds: 1)],
      ]) {
        final response = await generate({'tools': tools});
        expect(response, failedWith(StatusCode.invalidArgument));
      }
      expect(calls, isEmpty);
    });
  });

  group('image generation', () {
    final item = {
      'id': 'ig_1',
      'type': 'image_generation_call',
      'status': 'completed',
      'output_format': 'webp',
      'revised_prompt': 'A cat.',
      'result': 'UklGRg==',
    };

    test('is a media part, and replays from it', () {
      final message = fromResponsesResponse(
        responseJson(output: [item]),
        unwrapRoot: false,
        stored: true,
      ).message!;
      final part = message.content.single;
      expect(part.media!.url, 'data:image/webp;base64,UklGRg==');
      expect(part.media!.contentType, 'image/webp');
      expect(
        ((part.metadata!['openai'] as Map)['item'] as Map).containsKey(
          'result',
        ),
        isFalse,
      );
      expect(itemsOfModelMessage(message, stateless: true), [item]);
    });

    String typeOf(List<int> bytes, {String? format}) => fromResponsesResponse(
      responseJson(
        output: [
          {
            'id': 'ig_1',
            'type': 'image_generation_call',
            'status': 'completed',
            'output_format': ?format,
            'result': base64Encode([...bytes, 0, 1, 2, 3]),
          },
        ],
      ),
      unwrapRoot: false,
      stored: true,
    ).message!.content.single.media!.contentType!;

    test('takes its type from its bytes over output_format', () {
      expect(
        typeOf([0x89, ...ascii.encode('PNG\r\n'), 0x1a, 0x0a], format: 'jpeg'),
        'image/png',
      );
      expect(typeOf([0xff, 0xd8, 0xff], format: 'png'), 'image/jpeg');
      expect(typeOf(ascii.encode('GIF89a'), format: 'png'), 'image/gif');
      expect(
        typeOf(ascii.encode('RIFF\x00\x00\x00\x00WEBP'), format: 'png'),
        'image/webp',
      );
    });

    test('unknown bytes take output_format, then png', () {
      expect(
        typeOf(ascii.encode('RIFF\x00\x00\x00\x00WAVE'), format: 'webp'),
        'image/webp',
      );
      expect(typeOf([0, 0, 0, 0]), 'image/png');
    });

    test('a replaced image is sent; a remote one goes by id', () {
      final part = fromResponsesResponse(
        responseJson(output: [item]),
        unwrapRoot: false,
        stored: true,
      ).message!.content.single;
      Message withUrl(String url, {bool stored = true}) => Message(
        role: Role.model,
        metadata: {
          'openai': {'stored': stored},
        },
        content: [
          MediaPart(
            media: Media(url: url),
            metadata: part.metadata,
          ),
        ],
      );
      expect(
        itemsOfModelMessage(
          withUrl('data:image/png;base64,AAAA'),
          stateless: true,
        ).single['result'],
        'AAAA',
      );
      final remote = itemsOfModelMessage(
        withUrl('https://x.test/a.png'),
        stateless: true,
      ).single;
      expect(remote['id'], 'ig_1');
      expect(remote, containsPair('result', null));
      expect(
        itemsOfModelMessage(
          withUrl('https://x.test/a.png', stored: false),
          stateless: true,
        ),
        isEmpty,
      );
    });
  });

  group('image replay', () {
    final image = {
      'id': 'ig_1',
      'type': 'image_generation_call',
      'status': 'completed',
      'result': 'UklGRg==',
    };
    final reasoning = {
      'id': 'rs_1',
      'type': 'reasoning',
      'summary': [
        {'type': 'summary_text', 'text': 'thinking'},
      ],
    };
    Message messageOf(
      List<Map<String, dynamic>> output, {
      required bool? stored,
    }) {
      final message = fromResponsesResponse(
        responseJson(output: output),
        unwrapRoot: false,
        stored: stored ?? false,
      ).message!;
      if (stored != null) return message;
      return Message(role: Role.model, content: message.content);
    }

    test(
      'the model message records the store value it was sent with',
      () async {
        final unstored = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          prompt: 'hi',
        );
        final stored = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          prompt: 'hi',
          config: OpenAIResponsesOptions(store: true),
        );
        expect(
          (unstored.message!.metadata!['openai'] as Map)['stored'],
          isFalse,
        );
        expect((stored.message!.metadata!['openai'] as Map)['stored'], isTrue);
      },
    );

    test('an image from an unstored message is not sent, with a warning', () {
      final warnings = <String>[];
      final subscription = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(subscription.cancel);

      for (final stored in [false, null]) {
        final message = messageOf([
          image,
          messageItem('a cat'),
        ], stored: stored);
        expect(message.content.first.isMedia, isTrue);
        for (final stateless in [true, false]) {
          expect(
            itemsOfModelMessage(
              message,
              stateless: stateless,
            ).map((i) => i['type']),
            ['message'],
            reason: 'stored $stored, stateless $stateless',
          );
        }
      }
      expect(warnings, hasLength(4));
      expect(warnings, everyElement(contains('ig_1')));
    });

    test('a failed image generation is never sent', () {
      final failed = {
        'id': 'ig_2',
        'type': 'image_generation_call',
        'status': 'failed',
        'result': null,
      };
      for (final stored in [true, false]) {
        final message = messageOf([
          failed,
          messageItem('no image'),
        ], stored: stored);
        for (final stateless in [true, false]) {
          expect(
            itemsOfModelMessage(
              message,
              stateless: stateless,
            ).map((i) => i['type']),
            ['message'],
            reason: 'stored $stored, stateless $stateless',
          );
        }
      }
    });

    test('an image without an id is not sent, with a warning', () {
      final warnings = <String>[];
      final subscription = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(subscription.cancel);

      final items = itemsOfModelMessage(
        messageOf([
          {...image}..remove('id'),
          messageItem('a cat'),
        ], stored: true),
        stateless: false,
      );
      expect(items.map((i) => i['type']), ['message']);
      expect(warnings, [allOf(contains('generated image'), contains('no id'))]);
    });

    test('an image with a role other than assistant is not sent', () {
      final warnings = <String>[];
      final subscription = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(subscription.cancel);

      final items = itemsOfModelMessage(
        messageOf([
          {...image, 'role': 'developer'},
        ], stored: true),
        stateless: false,
      );
      expect(items, isEmpty);
      expect(warnings, [
        allOf(contains("'image_generation_call'"), contains("'developer'")),
      ]);
    });

    test('an image from a stored message keeps its id without storage', () {
      final items = itemsOfModelMessage(
        messageOf([reasoning, image, messageItem('a cat')], stored: true),
        stateless: true,
      );
      expect(items.map((i) => i['type']), ['image_generation_call', 'message']);
      expect(items.first['id'], 'ig_1');
      expect(items.last, isNot(contains('id')));
    });

    test('a repeated stored image is sent once, with a warning', () async {
      final warnings = <String>[];
      final subscription = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(subscription.cancel);

      final message = messageOf([image, messageItem('a cat')], stored: true);
      final ask = Message(
        role: Role.user,
        content: [TextPart(text: 'Again.')],
      );
      for (final store in [true, false]) {
        await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [ask, message, ask, message, ask],
          // An id the history does not hold: the stored request then sends the
          // whole history instead of chaining onto a message in it.
          config: OpenAIResponsesOptions(
            store: store,
            previousResponseId: store ? 'resp_elsewhere' : null,
          ),
        );
        final images = (calls.last.body['input'] as List).cast<Map>().where(
          (i) => i['type'] == 'image_generation_call',
        );
        expect(images, hasLength(1), reason: 'store $store');
        expect(images.single['id'], 'ig_1', reason: 'store $store');
      }
      expect(warnings, hasLength(2));
      expect(warnings, everyElement(contains('ig_1')));
    });

    test('a second turn after an unstored image does not send it', () async {
      calls = [];
      final client = responsesWire(
        calls,
        reply: (_) => responseJson(output: [image, messageItem('a cat')]),
      );
      final imageAi = Genkit(
        isDevEnv: false,
        plugins: [openAI(apiKey: 'test-key', httpClient: client)],
      );
      addTearDown(imageAi.shutdown);
      final first = await imageAi.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'Draw a cat.',
      );
      await imageAi.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          ...first.messages,
          Message(
            role: Role.user,
            content: [TextPart(text: 'What was it?')],
          ),
        ],
      );
      final replayed = (calls.last.body['input'] as List)
          .map((i) => (i as Map)['type'])
          .toList();
      expect(replayed, isNot(contains('image_generation_call')));
      expect(replayed, contains('message'));
    });
  });

  group('previousResponseId', () {
    Message model(String text, {String? responseId, bool stored = true}) =>
        Message(
          role: Role.model,
          content: [TextPart(text: text)],
          metadata: responseId == null
              ? null
              : {
                  'openai': {'responseId': responseId, 'stored': stored},
                },
        );
    Message user(String text) => Message(
      role: Role.user,
      content: [TextPart(text: text)],
    );

    Future<Map<String, dynamic>> bodyFor(
      List<Message> messages, {
      String? previous = 'resp_config',
      bool? store,
    }) async {
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: messages,
        config: OpenAIResponsesOptions(
          previousResponseId: previous,
          store: store,
        ),
      );
      return calls.single.body;
    }

    /// The role of each message in [body]'s input, or the type of an item
    /// without a role.
    List<Object?> inputKinds(Map<String, dynamic> body) => [
      for (final item in (body['input'] as List).cast<Map>())
        item['role'] ?? item['type'],
    ];

    /// A Genkit whose model calls `lookup` on its first turn, and answers `ok`
    /// after that. Response ids count up from `resp_turn_1`.
    Genkit toolLoopAi() {
      var turn = 0;
      final ai = Genkit(
        isDevEnv: false,
        plugins: [
          openAI(
            apiKey: 'test-key',
            httpClient: responsesWire(
              calls,
              reply: (body) {
                turn++;
                return {
                  ...responseJson(
                    id: 'resp_turn_$turn',
                    output: turn == 1
                        ? [
                            {
                              'id': 'fc_1',
                              'type': 'function_call',
                              'status': 'completed',
                              'call_id': 'call_1',
                              'name': 'lookup',
                              'arguments': '{}',
                            },
                          ]
                        : null,
                  ),
                  'previous_response_id': body['previous_response_id'],
                };
              },
            ),
          ),
        ],
      );
      addTearDown(ai.shutdown);
      ai.defineTool(
        name: 'lookup',
        description: 'Looks up a thing',
        fn: (input, ctx) async => .response('found'),
      );
      return ai;
    }

    test('with no model message, sends everything and the config id', () async {
      final body = await bodyFor([
        Message(
          role: Role.system,
          content: [TextPart(text: 'Be brief.')],
        ),
        user('hi'),
      ]);
      expect(body['previous_response_id'], 'resp_config');
      expect(body['store'], isTrue);
      expect(body['instructions'], 'Be brief.');
      expect(body['input'], hasLength(1));
    });

    test('chains onto the newest stored response from its own on', () async {
      Message system(String text) => Message(
        role: Role.system,
        content: [TextPart(text: text)],
      );
      final body = await bodyFor([
        system('Be brief.'),
        user('one'),
        model('a', responseId: 'resp_1'),
        system('Use metric.'),
        user('two'),
        model('b', responseId: 'resp_2'),
        system('Be formal.'),
        user('three'),
      ], previous: 'resp_1');
      expect(body['previous_response_id'], 'resp_2');
      expect(body['instructions'], 'Be brief.');
      expect(body['input'], [
        {'role': 'developer', 'content': 'Be formal.'},
        {
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'three'},
          ],
        },
      ]);
    });

    test('falls back to the config id for a history from elsewhere', () async {
      final body = await bodyFor([user('one'), model('a'), user('two')]);
      expect(body['previous_response_id'], 'resp_config');
      expect(body['input'], hasLength(3));
    });

    test(
      'an id the history does not hold is chained on with the whole history',
      () async {
        final body = await bodyFor([
          user('one'),
          model('a', responseId: 'resp_1'),
          user('two'),
        ]);
        expect(body['previous_response_id'], 'resp_config');
        expect(body['input'], hasLength(3));
      },
    );

    test(
      'replays model messages without an id after the chain point',
      () async {
        final body = await bodyFor([
          user('u1'),
          model('m1', responseId: 'resp_1'),
          user('u2'),
          model('m2'),
          user('u3'),
        ], previous: 'resp_1');
        expect(body['previous_response_id'], 'resp_1');
        expect(
          (body['input'] as List).map(
            (i) => (((i as Map)['content'] as List).single as Map)['text'],
          ),
          ['u2', 'm2', 'u3'],
        );
      },
    );

    test(
      'chains onto the newest stored response, skipping an unstored one',
      () async {
        final body = await bodyFor([
          user('u1'),
          model('m1', responseId: 'resp_1'),
          user('u2'),
          model('m2', responseId: 'resp_2', stored: false),
          user('u3'),
        ], previous: 'resp_1');
        expect(body['previous_response_id'], 'resp_1');
        expect(
          (body['input'] as List).map(
            (i) => (((i as Map)['content'] as List).single as Map)['text'],
          ),
          ['u2', 'm2', 'u3'],
        );
      },
    );

    test(
      'with no stored response, sends everything and the config id',
      () async {
        final body = await bodyFor([
          user('one'),
          model('a', responseId: 'resp_1', stored: false),
          user('two'),
        ]);
        expect(body['previous_response_id'], 'resp_config');
        expect(body['input'], hasLength(3));
      },
    );

    test('chains onto a stored response made from the config id', () async {
      final body = await bodyFor([
        user('one'),
        Message(
          role: Role.model,
          content: [TextPart(text: 'a')],
          metadata: {
            'openai': {
              'responseId': 'resp_1',
              'previousResponseId': 'resp_config',
              'stored': true,
            },
          },
        ),
        user('two'),
      ]);
      expect(body['previous_response_id'], 'resp_1');
      expect(
        (body['input'] as List).map(
          (i) => (((i as Map)['content'] as List).single as Map)['text'],
        ),
        ['two'],
      );
    });

    test('a prompt-only tool loop chains onto each new response', () async {
      final response = await toolLoopAi().generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['lookup'],
        config: OpenAIResponsesOptions(previousResponseId: 'resp_config'),
      );
      expect(response.text, 'ok');
      expect(response.message!.metadata?['openai'], {
        'responseId': 'resp_turn_2',
        'previousResponseId': 'resp_turn_1',
        'stored': true,
      });
      expect(calls.map((c) => c.body['previous_response_id']), [
        'resp_config',
        'resp_turn_1',
      ]);
      expect((calls[1].body['input'] as List).map((i) => (i as Map)['type']), [
        'function_call_output',
      ]);
    });

    test(
      'sends everything when its newest direct follow-up is not stored',
      () async {
        Message followUp(String id, {required bool stored}) => Message(
          role: Role.model,
          content: [TextPart(text: id)],
          metadata: {
            'openai': {
              'responseId': id,
              'previousResponseId': 'resp_config',
              'stored': stored,
            },
          },
        );
        final body = await bodyFor([
          user('one'),
          followUp('resp_1', stored: true),
          user('two'),
          followUp('resp_2', stored: false),
          user('three'),
        ]);
        expect(body['previous_response_id'], 'resp_config');
        expect(body['input'], hasLength(5));
      },
    );

    test('an explicit store: true is kept', () async {
      expect((await bodyFor([user('hi')], store: true))['store'], isTrue);
    });

    test('store: false chains onto the config id, unstored', () async {
      final body = await bodyFor([user('hi')], store: false);
      expect(body['previous_response_id'], 'resp_config');
      expect(body['store'], isFalse);
      expect(body['input'], hasLength(1));
    });

    test(
      'no turn chains onto a store: false response, and each resends it',
      () async {
        final ai = toolLoopAi();
        final unstored = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [
            user('one'),
            model('a', responseId: 'resp_1'),
            user('two'),
          ],
          toolNames: ['lookup'],
          config: OpenAIResponsesOptions(
            previousResponseId: 'resp_1',
            store: false,
          ),
        );
        await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [...unstored.messages, user('three')],
          config: OpenAIResponsesOptions(previousResponseId: 'resp_1'),
        );
        expect(calls.map((c) => c.body['previous_response_id']), [
          'resp_1',
          'resp_1',
          'resp_1',
        ]);
        expect(calls.map((c) => c.body['store']), [false, false, true]);
        expect(calls.map((c) => inputKinds(c.body)), [
          ['user'],
          ['user', 'function_call', 'function_call_output'],
          [
            'user',
            'function_call',
            'function_call_output',
            'assistant',
            'user',
          ],
        ]);
      },
    );

    test('a prompt-only store: false tool loop resends every turn', () async {
      await toolLoopAi().generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['lookup'],
        config: OpenAIResponsesOptions(
          previousResponseId: 'resp_config',
          store: false,
        ),
      );
      expect(calls.map((c) => c.body['previous_response_id']), [
        'resp_config',
        'resp_config',
      ]);
      expect(inputKinds(calls.last.body), [
        'user',
        'function_call',
        'function_call_output',
      ]);
    });

    test('an empty id is unset', () async {
      for (final store in [null, false]) {
        calls.clear();
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [
            user('one'),
            model('a', responseId: 'resp_1'),
            user('two'),
          ],
          config: OpenAIResponsesOptions(previousResponseId: '', store: store),
        );
        expect(response.text, isNotEmpty, reason: '$store');
        final body = calls.single.body;
        expect(body, isNot(contains('previous_response_id')));
        expect(body['store'], isFalse);
        expect(body['input'], hasLength(3));
      }
    });

    test('without it, the whole history goes and no id', () async {
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [
          user('one'),
          model('a', responseId: 'resp_1'),
          user('two'),
        ],
      );
      final body = calls.single.body;
      expect(body, isNot(contains('previous_response_id')));
      expect(body['input'], hasLength(3));
    });

    test('store: true chains onto the newest stored response', () async {
      Message system(String text) => Message(
        role: Role.system,
        content: [TextPart(text: text)],
      );
      final body = await bodyFor(
        [
          system('Be brief.'),
          user('one'),
          model('a', responseId: 'resp_1'),
          user('two'),
          model('b', responseId: 'resp_2'),
          system('Be formal.'),
          user('three'),
          model('c', responseId: 'resp_3', stored: false),
          user('four'),
        ],
        previous: null,
        store: true,
      );
      expect(body['previous_response_id'], 'resp_2');
      expect(body['store'], isTrue);
      expect(body['instructions'], 'Be brief.');
      expect(inputKinds(body), ['developer', 'user', 'assistant', 'user']);
    });

    test('store: true with no stored response sends everything', () async {
      final body = await bodyFor(
        [
          user('one'),
          model('a', responseId: 'resp_1', stored: false),
          user('two'),
          model('b'),
          user('three'),
          model('c', responseId: ''),
          user('four'),
        ],
        previous: null,
        store: true,
      );
      expect(body, isNot(contains('previous_response_id')));
      expect(body['store'], isTrue);
      expect(body['input'], hasLength(7));
    });

    test('a store: true tool loop chains onto each new response', () async {
      final ai = toolLoopAi();
      final first = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['lookup'],
        config: OpenAIResponsesOptions(store: true),
      );
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [...first.messages, user('more')],
        config: OpenAIResponsesOptions(store: true),
      );
      expect(calls.map((c) => c.body['previous_response_id']), [
        null,
        'resp_turn_1',
        'resp_turn_2',
      ]);
      expect(calls.map((c) => inputKinds(c.body)), [
        ['user'],
        ['function_call_output'],
        ['user'],
      ]);
    });
  });
}
