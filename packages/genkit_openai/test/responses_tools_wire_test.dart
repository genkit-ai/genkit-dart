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
