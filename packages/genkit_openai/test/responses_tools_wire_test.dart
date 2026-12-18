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
import 'package:test/test.dart';

import 'responses_wire_client.dart';

void main() {
  late List<WireCall> calls;
  late Genkit ai;
  late int toolRuns;

  void setUpGenkit({
    Map<String, dynamic> Function(Map<String, dynamic> body)? reply,
    List<CustomModelDefinition>? models,
    String? baseUrl,
  }) {
    calls = [];
    toolRuns = 0;
    ai = Genkit(
      isDevEnv: false,
      plugins: [
        openAI(
          apiKey: 'test-key',
          baseUrl: baseUrl,
          httpClient: responsesWire(calls, reply: reply),
          models: models,
        ),
      ],
    );
    addTearDown(ai.shutdown);
    ai.defineTool(
      name: 'record_total',
      description: 'Record a total',
      fn: (input, ctx) async {
        toolRuns++;
        return .response({'recorded': true});
      },
    );
  }

  /// Calls the tool on the first turn and answers on the next.
  Map<String, dynamic> toolThenAnswer(Map<String, dynamic> body) {
    final answered = (body['input'] as List).any(
      (item) => (item as Map)['type'] == 'function_call_output',
    );
    return answered ? responseJson() : fixture('function_call.json');
  }

  group('function tools', () {
    test('go flat and non-strict', () async {
      setUpGenkit();
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['record_total'],
      );
      expect(calls.single.body['tools'], [
        {
          'type': 'function',
          'name': 'record_total',
          'description': 'Record a total',
          'parameters': {'type': 'object', 'properties': {}},
          'strict': false,
        },
      ]);
    });

    test('a tool loop replays the turn and sends the output', () async {
      setUpGenkit(reply: toolThenAnswer);
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'Add up and record.',
        toolNames: ['record_total'],
      );
      expect(response.text, 'ok');
      expect(toolRuns, 1);
      expect(calls, hasLength(2));
      final first = fixture('function_call.json')['output'] as List;
      expect(calls[1].body['input'], [
        {
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'Add up and record.'},
          ],
        },
        ...first,
        {
          'type': 'function_call_output',
          'call_id': 'call_1',
          'output': '{"recorded":true}',
        },
      ]);
    });
  });

  group('a tool that returns parts', () {
    const png = 'data:image/png;base64,iVBORw0KGgo=';
    const pdf = 'data:application/pdf;base64,JVBERi0=';

    late List<String> warnings;

    /// The items sent for a tool that returned [output] and [parts]: the
    /// `function_call_output`, then any media item.
    Future<List<Object?>> sent(
      Object? output,
      List<Part> parts, {
      OpenAIResponsesOptions? config,
    }) async {
      setUpGenkit(reply: toolThenAnswer);
      warnings = [];
      final sub = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(sub.cancel);
      ai.defineTool(
        name: 'record_total',
        description: 'Record a total',
        fn: (input, ctx) async => .response(output, parts: parts),
      );
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['record_total'],
        config: config,
      );
      expect(response.error, isNull);
      final input = calls[1].body['input'] as List;
      return input.sublist(
        input.indexWhere((i) => (i as Map)['type'] == 'function_call_output'),
      );
    }

    Map<String, dynamic> toolOutput(String output) => {
      'type': 'function_call_output',
      'call_id': 'call_1',
      'output': output,
    };

    Map<String, dynamic> image(String url, [String detail = 'auto']) => {
      'type': 'input_image',
      'image_url': url,
      'detail': detail,
    };

    const header = {
      'type': 'input_text',
      'text': 'Media returned by tool "record_total":',
    };

    test('sends images and PDFs in a user item after the output', () async {
      expect(
        await sent(
          {'ok': true},
          [
            TextPart(text: 'The chart:'),
            MediaPart(media: Media(url: png)),
            MediaPart(media: Media(url: pdf)),
            MediaPart(
              media: Media(
                url: 'https://example.com/a.png',
                contentType: 'image/png',
              ),
            ),
            MediaPart(media: Media(url: 'https://example.com/b')),
          ],
        ),
        [
          toolOutput(
            '{"ok":true}\n\nThe chart:\n\n'
            '[4 media part(s) follow in the next message]',
          ),
          {
            'role': 'user',
            'content': [
              header,
              image(png),
              {
                'type': 'input_file',
                'filename': 'document.pdf',
                'file_data': pdf,
              },
              image('https://example.com/a.png'),
              image('https://example.com/b'),
            ],
          },
        ],
      );
    });

    test('applies visualDetailLevel to an image', () async {
      final [_, media] = await sent(null, [
        MediaPart(media: Media(url: png)),
      ], config: OpenAIResponsesOptions(visualDetailLevel: 'low'));
      expect((media as Map)['content'], [header, image(png, 'low')]);
    });

    test('sends text, data and resources in the output', () async {
      expect(
        await sent('done', [
          TextPart(text: 'a'),
          DataPart(data: {'k': 1}),
          ResourcePart(resource: {'uri': 'file:///a.txt'}),
        ]),
        [toolOutput('done\n\na\n\n{"k":1}\n\nResource: file:///a.txt')],
      );
    });

    test('decodes base64 text files into the output', () async {
      expect(
        await sent(null, [
          MediaPart(
            media: Media(
              url: 'data:text/plain;base64,aGVsbG8=',
              contentType: 'text/plain',
            ),
          ),
          MediaPart(
            media: Media(url: 'data:text/csv;charset=utf-8;base64,YSxi'),
          ),
        ]),
        [toolOutput('hello\n\na,b')],
      );
    });

    test('sends an empty output for a tool that returned nothing', () async {
      expect(await sent(null, []), [toolOutput('')]);
      expect(await sent(null, [TextPart(text: 'a')]), [toolOutput('a')]);
    });

    test('replaces media the API does not take with a note', () async {
      expect(
        await sent('done', [
          MediaPart(media: Media(url: 'data:audio/mpeg;base64,SUQz')),
          MediaPart(media: Media(url: 'data:video/mp4;base64,AAAA')),
          MediaPart(
            media: Media(
              url: 'https://example.com/a.pdf',
              contentType: 'application/pdf',
            ),
          ),
          MediaPart(
            media: Media(
              url: 'https://example.com/a.txt',
              contentType: 'text/plain',
            ),
          ),
          MediaPart(
            media: Media(
              url: 'data:application/octet-stream;base64,AAAA',
              contentType: 'application/octet-stream',
            ),
          ),
          MediaPart(
            media: Media(
              url: 'data:text/plain,hello',
              contentType: 'text/plain',
            ),
          ),
          MediaPart(media: Media(url: 'data:text/plain;base64,!!!!')),
        ]),
        [
          toolOutput(
            [
              'done',
              for (final type in [
                'audio/mpeg',
                'video/mp4',
                'application/pdf',
                'text/plain',
                'application/octet-stream',
                'text/plain',
                'text/plain',
              ])
                '[$type content omitted: not supported by the model]',
            ].join('\n\n'),
          ),
        ],
      );
      expect(warnings, hasLength(7));
      expect(
        warnings,
        everyElement(
          allOf(
            contains('record_total'),
            isNot(contains('example.com')),
            isNot(contains('hello')),
            isNot(contains('AAAA')),
          ),
        ),
      );
      expect(warnings.first, contains('audio/mpeg'));
    });

    test('sends one media item after parallel tool calls', () async {
      setUpGenkit(
        reply: (body) {
          final answered = (body['input'] as List).any(
            (item) => (item as Map)['type'] == 'function_call_output',
          );
          if (answered) return responseJson();
          return responseJson(
            output: [
              for (final (id, name) in [
                ('call_1', 'chart'),
                ('call_2', 'lookup'),
                ('call_3', 'scan'),
              ])
                {
                  'type': 'function_call',
                  'id': 'fc_$id',
                  'call_id': id,
                  'name': name,
                  'arguments': '{}',
                  'status': 'completed',
                },
            ],
          );
        },
      );
      for (final (name, parts) in [
        ('chart', [MediaPart(media: Media(url: png))]),
        ('lookup', [TextPart(text: 'found')]),
        ('scan', [TextPart(text: 'page 1'), MediaPart(media: Media(url: pdf))]),
      ]) {
        ai.defineTool(
          name: name,
          description: name,
          fn: (input, ctx) async => .response('$name ran', parts: parts),
        );
      }
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['chart', 'lookup', 'scan'],
      );
      expect(response.error, isNull);
      final input = calls[1].body['input'] as List;
      expect(input.sublist(4), [
        {
          'type': 'function_call_output',
          'call_id': 'call_1',
          'output': 'chart ran\n\n[1 media part(s) follow in the next message]',
        },
        {
          'type': 'function_call_output',
          'call_id': 'call_2',
          'output': 'lookup ran\n\nfound',
        },
        {
          'type': 'function_call_output',
          'call_id': 'call_3',
          'output':
              'scan ran\n\npage 1\n\n'
              '[1 media part(s) follow in the next message]',
        },
        {
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': 'Media returned by tool "chart":'},
            image(png),
            {'type': 'input_text', 'text': 'Media returned by tool "scan":'},
            {
              'type': 'input_file',
              'filename': 'document.pdf',
              'file_data': pdf,
            },
          ],
        },
      ]);
    });
  });

  group('tool responses in the history', () {
    /// The input items sent for a tool message with [responses].
    Future<List<Object?>> sentFor(
      List<Map<String, dynamic>> responses, {
      OpenAIResponsesOptions? config,
    }) async {
      setUpGenkit();
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        messages: [toolMessage(responses)],
        config: config,
      );
      expect(response.error, isNull);
      return calls.single.body['input'] as List;
    }

    /// The `output` sent for a tool that returned [content].
    Future<Object?> outputFor(List<Map<String, dynamic>> content) async {
      final [item, ...] = await sentFor([
        {'name': 'fetch', 'ref': 'call_1', 'content': content},
      ]);
      return (item as Map)['output'];
    }

    Map<String, dynamic> media(String url, [String? contentType]) => {
      'media': {'url': url, 'contentType': ?contentType},
    };

    String note(String type) =>
        '[$type content omitted: not supported by the model]';

    test('sends outputs, notes and media as the JS plugin does', () async {
      expect(
        await sentFor([
          {
            'name': 'search',
            'ref': 'call_1',
            'content': [
              {'text': 'found'},
              {
                'resource': {'uri': 'file:///a.txt'},
              },
              media('data:text/plain;base64,aGVsbG8=', 'text/plain'),
            ],
          },
          {
            'name': 'render',
            'ref': 'call_2',
            'output': {'ok': true},
            'content': [
              media('https://x.test/a.png'),
              media('data:application/pdf;base64,JVBERg==', 'application/pdf'),
              media('data:audio/wav;base64,UklGRg==', 'audio/wav'),
            ],
          },
        ], config: OpenAIResponsesOptions(visualDetailLevel: 'low')),
        [
          {
            'type': 'function_call_output',
            'call_id': 'call_1',
            'output': 'found\n\nResource: file:///a.txt\n\nhello',
          },
          {
            'type': 'function_call_output',
            'call_id': 'call_2',
            'output':
                '{"ok":true}\n\n${note('audio/wav')}\n\n'
                '[2 media part(s) follow in the next message]',
          },
          {
            'role': 'user',
            'content': [
              {
                'type': 'input_text',
                'text': 'Media returned by tool "render":',
              },
              {
                'type': 'input_image',
                'image_url': 'https://x.test/a.png',
                'detail': 'low',
              },
              {
                'type': 'input_file',
                'filename': 'document.pdf',
                'file_data': 'data:application/pdf;base64,JVBERg==',
              },
            ],
          },
        ],
      );
    });

    test(
      'reads a data URL type with parameters and lowercases types',
      () async {
        const pdf = 'data:application/pdf;name=a.pdf;base64,JVBERg==';
        expect(
          await sentFor([
            {
              'name': 'fetch',
              'ref': 'call_1',
              'content': [
                media('data:text/plain;charset=utf-8;base64,aGVsbG8='),
                media('data:audio/wav;charset=utf-8;base64,UklGRg=='),
                media(pdf, 'Application/PDF'),
              ],
            },
          ]),
          [
            {
              'type': 'function_call_output',
              'call_id': 'call_1',
              'output':
                  'hello\n\n${note('audio/wav')}\n\n'
                  '[1 media part(s) follow in the next message]',
            },
            {
              'role': 'user',
              'content': [
                {
                  'type': 'input_text',
                  'text': 'Media returned by tool "fetch":',
                },
                {
                  'type': 'input_file',
                  'filename': 'document.pdf',
                  'file_data': pdf,
                },
              ],
            },
          ],
        );
      },
    );

    test('contentType wins over the data URL type', () async {
      const png = 'data:image/png;base64,iVBORw0KGgo=';
      final [item, user] = await sentFor([
        {
          'name': 'fetch',
          'ref': 'call_1',
          'content': [
            media(png, 'audio/wav'),
            media('data:audio/wav;base64,UklGRg==', 'image/png'),
          ],
        },
      ]);
      expect(
        (item as Map)['output'],
        '${note('audio/wav')}\n\n[1 media part(s) follow in the next message]',
      );
      expect((user as Map)['content'], [
        {'type': 'input_text', 'text': 'Media returned by tool "fetch":'},
        {
          'type': 'input_image',
          'image_url': 'data:audio/wav;base64,UklGRg==',
          'detail': 'auto',
        },
      ]);
    });

    test('a data URL with an empty payload has no type of its own', () async {
      final [item, user] = await sentFor([
        {
          'name': 'fetch',
          'ref': 'call_1',
          'content': [
            media('data:image/png;base64,'),
            media('data:text/plain;base64,'),
            media('data:text/plain;base64,', 'text/plain'),
          ],
        },
      ]);
      expect(
        (item as Map)['output'],
        '${note('text/plain')}\n\n[2 media part(s) follow in the next message]',
      );
      expect((user as Map)['content'], [
        {'type': 'input_text', 'text': 'Media returned by tool "fetch":'},
        for (final url in ['data:image/png;base64,', 'data:text/plain;base64,'])
          {'type': 'input_image', 'image_url': url, 'detail': 'auto'},
      ]);
    });

    test('base64 text is decoded as atob and TextDecoder do', () async {
      for (final (url, text) in [
        ('data:text/plain;base64,\naGk=', 'hi'),
        ('data:text/plain;base64,aG Vs\tbG8\r\n=', 'hello'),
        ('data:text/plain;base64,aGVsbG9=', 'hello'),
        ('data:text/plain;base64,aP9p', 'h�i'),
        ('data:text/plain;base64,77u/77u/aGk=', '﻿hi'),
        ('data:text/plain;base64,77u/aGk=', 'hi'),
      ]) {
        expect(await outputFor([media(url)]), text, reason: url);
      }
    });

    test('text that is not in a base64 data URL becomes a note', () async {
      expect(
        await outputFor([media('data:text/plain,aGk=', 'text/plain')]),
        note('text/plain'),
      );
    });

    test('an explicit null output is sent as JSON', () async {
      final items = await sentFor([
        {'name': 'a', 'ref': 'call_1', 'output': null},
        {'name': 'b', 'ref': 'call_2'},
      ]);
      expect([for (final item in items) (item as Map)['output']], ['null', '']);
    });

    for (final (label, ref) in [('a missing', null), ('an empty', '')]) {
      test('$label ref is refused', () async {
        setUpGenkit();
        final response = await ai.generate(
          model: openAI.responsesModel('gpt-5.4-nano'),
          messages: [
            toolMessage([
              {'name': 'fetch', 'ref': ?ref, 'output': 'x'},
            ]),
          ],
        );
        expect(response, failedWith(StatusCode.invalidArgument));
      });
    }
  });

  group('tool_choice', () {
    Future<List<Object?>> choices(ToolChoice? choice) async {
      setUpGenkit(reply: toolThenAnswer);
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['record_total'],
        toolChoice: choice,
      );
      return [for (final call in calls) call.body['tool_choice']];
    }

    test('required relaxes to auto after a tool response', () async {
      expect(await choices(.required), ['required', 'auto']);
    });

    test('auto and none are sent as set', () async {
      expect((await choices(.auto)).first, 'auto');
      setUpGenkit();
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['record_total'],
        toolChoice: .none,
      );
      expect(calls.single.body['tool_choice'], 'none');
    });

    test('is unset when unset', () async {
      expect(await choices(null), [null, null]);
    });

    test('is not sent without tools', () async {
      setUpGenkit();
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolChoice: .required,
      );
      expect(calls.single.body, isNot(contains('tool_choice')));
      expect(calls.single.body, isNot(contains('tools')));
    });

    test('an unknown value is refused', () async {
      setUpGenkit();
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        toolNames: ['record_total'],
        toolChoice: ToolChoice('record_total'),
      );
      expect(response, failedWith(StatusCode.invalidArgument));
    });
  });

  group('a model that takes tools on Responses only', () {
    test('is refused tools on chat_completions', () async {
      setUpGenkit();
      for (final id in ['gpt-6-astra', 'gpt-6-astra-healthcare']) {
        final response = await ai.generate(
          model: openAI.model(id),
          prompt: 'hi',
          toolNames: ['record_total'],
        );
        expect(
          response,
          failedWith(
            StatusCode.invalidArgument,
            allOf(contains('chat_completions'), contains('responsesModel')),
          ),
          reason: id,
        );
      }
      expect(calls, isEmpty);
    });

    test('takes them on responses', () async {
      setUpGenkit();
      await ai.generate(
        model: openAI.responsesModel('gpt-6-astra'),
        prompt: 'hi',
        toolNames: ['record_total'],
      );
      expect(calls.single.path, endsWith('/responses'));
    });

    test('takes chat without tools', () async {
      setUpGenkit();
      await ai.generate(model: openAI.model('gpt-6-astra'), prompt: 'hi');
      expect(calls.single.path, endsWith('/chat/completions'));
    });

    test('on OpenAI\'s regional host, is refused tools too', () async {
      setUpGenkit(baseUrl: 'https://eu.api.openai.com/v1');
      final response = await ai.generate(
        model: openAI.model('gpt-6-astra'),
        prompt: 'hi',
        toolNames: ['record_total'],
      );
      expect(response, failedWith(StatusCode.invalidArgument));
      expect(calls, isEmpty);
    });

    test('behind a custom host, is sent tools on chat_completions', () async {
      setUpGenkit(baseUrl: 'https://proxy.example.com/v1');
      await ai.generate(
        model: openAI.model('gpt-6-astra'),
        prompt: 'hi',
        toolNames: ['record_total'],
      );
      expect(calls.single.path, endsWith('/chat/completions'));
      expect(calls.single.body['tools'], hasLength(1));
    });

    test('a declared model is left to the API', () async {
      setUpGenkit(models: [const CustomModelDefinition(name: 'gpt-6-astra')]);
      await ai.generate(
        model: openAI.model('gpt-6-astra'),
        prompt: 'hi',
        toolNames: ['record_total'],
      );
      expect(calls.single.path, endsWith('/chat/completions'));
    });
  });
}

/// A tool message with tool [responses] given as JSON, as a stored history
/// holds them.
Message toolMessage(List<Map<String, dynamic>> responses) => Message.fromJson({
  'role': 'tool',
  'content': [
    for (final response in responses) {'toolResponse': response},
  ],
});
