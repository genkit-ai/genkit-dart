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

    /// The `output` sent for a tool that returned [output] and [parts].
    Future<Object?> sent(
      Object? output,
      List<Part> parts, {
      OpenAIResponsesOptions? config,
    }) async {
      setUpGenkit(reply: toolThenAnswer);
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
      final item = (calls[1].body['input'] as List).last as Map;
      expect(item['type'], 'function_call_output');
      expect(item['call_id'], 'call_1');
      return item['output'];
    }

    test('sends an image and a file in the tool output', () async {
      expect(
        await sent(
          {'ok': true},
          [
            TextPart(text: 'The chart:'),
            MediaPart(media: Media(url: png)),
            MediaPart(media: Media(url: pdf)),
          ],
        ),
        [
          {'type': 'input_text', 'text': '{"ok":true}'},
          {'type': 'input_text', 'text': 'The chart:'},
          {'type': 'input_image', 'image_url': png, 'detail': 'auto'},
          {'type': 'input_file', 'filename': 'document.pdf', 'file_data': pdf},
        ],
      );
    });

    test('sends media by URL', () async {
      expect(
        await sent(null, [
          MediaPart(
            media: Media(
              url: 'https://example.com/a.png',
              contentType: 'image/png',
            ),
          ),
          MediaPart(
            media: Media(
              url: 'https://example.com/a.pdf',
              contentType: 'application/pdf',
            ),
          ),
        ]),
        [
          {
            'type': 'input_image',
            'image_url': 'https://example.com/a.png',
            'detail': 'auto',
          },
          {'type': 'input_file', 'file_url': 'https://example.com/a.pdf'},
        ],
      );
    });

    test('applies visualDetailLevel to an image', () async {
      final output = await sent(null, [
        MediaPart(media: Media(url: png)),
      ], config: OpenAIResponsesOptions(visualDetailLevel: 'low'));
      expect((output as List).single, containsPair('detail', 'low'));
    });

    test('stays a string when no part is media', () async {
      expect(
        await sent('done', [
          TextPart(text: 'a'),
          DataPart(data: {'k': 1}),
          ResourcePart(resource: {'uri': 'file:///a.txt'}),
        ]),
        'done\n\na\n\n{"k":1}\n\nResource: file:///a.txt',
      );
    });

    test('sends only the parts when there is no output', () async {
      expect(await sent(null, [TextPart(text: 'a')]), 'a');
    });

    test('names audio and video it leaves out', () async {
      final warnings = <String>[];
      final sub = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(sub.cancel);
      expect(
        await sent('done', [
          MediaPart(media: Media(url: 'data:audio/mpeg;base64,SUQz')),
          MediaPart(media: Media(url: 'data:video/mp4;base64,AAAA')),
        ]),
        'done\n\n[audio/mpeg content omitted: not supported by the model]'
        '\n\n[video/mp4 content omitted: not supported by the model]',
      );
      expect(warnings, [
        allOf(contains('record_total'), contains('audio/mpeg')),
        allOf(contains('record_total'), contains('video/mp4')),
      ]);
    });

    test('leaves out data URLs that are not base64', () async {
      final warnings = <String>[];
      final sub = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(sub.cancel);
      expect(
        await sent('done', [
          MediaPart(media: Media(url: 'data:text/plain,hello')),
          MediaPart(media: Media(url: 'data:image/svg+xml;utf8,<svg/>')),
        ]),
        'done\n\n[text/plain content omitted: not supported by the model]'
        '\n\n[image/svg+xml content omitted: not supported by the model]',
      );
      expect(warnings, [
        allOf(contains('text/plain'), isNot(contains('hello'))),
        allOf(contains('image/svg+xml'), isNot(contains('<svg/>'))),
      ]);
    });

    test('leaves out application/octet-stream', () async {
      expect(
        await sent('done', [
          MediaPart(
            media: Media(
              url: 'data:application/octet-stream;base64,AAAA',
              contentType: 'application/octet-stream',
            ),
          ),
        ]),
        'done\n\n[application/octet-stream content omitted: not supported by '
        'the model]',
      );
    });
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
