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

import 'package:genkit/plugin.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:genkit_openai/src/openai_plugin.dart';
import 'package:genkit_openai/src/provider.dart';
import 'package:genkit_openai/src/responses_options.dart'
    show OpenAIModelOptions;
import 'package:test/test.dart';

import 'responses_wire_client.dart';

/// Keys the Responses transport drops, so its typed options leave them out.
const _chatOnlyKeys = {'stop', 'presencePenalty', 'frequencyPenalty', 'seed'};

Map<String, dynamic> _properties(Map<String, dynamic> schema) =>
    (schema['properties'] as Map).cast<String, dynamic>();

void main() {
  group('OpenAIResponsesOptions', () {
    test('defaults transport to responses', () {
      expect(OpenAIResponsesOptions().toJson(), {'transport': 'responses'});
      expect(OpenAIResponsesOptions(temperature: 0).toJson(), {
        'temperature': 0,
        'transport': 'responses',
      });
    });

    test('keeps an explicit transport', () {
      expect(
        OpenAIResponsesOptions(transport: 'chat_completions').transport,
        'chat_completions',
      );
    });

    test('parses through its schema', () {
      final options = OpenAIResponsesOptions.$schema.parse({
        'transport': 'responses',
        'store': true,
      });
      expect(options, isA<OpenAIResponsesOptions>());
      expect(options.store, isTrue);
    });

    test('parsing defaults transport to responses', () {
      expect(
        OpenAIResponsesOptions.$schema.parse({'store': true}).transport,
        'responses',
      );
      expect(
        OpenAIResponsesOptions.$schema.parse({
          'transport': 'chat_completions',
        }).transport,
        'chat_completions',
      );
    });

    test('its schema leaves out the chat-only keys', () {
      final union = _properties(OpenAIModelOptions.$schema.jsonSchema());
      expect(
        _properties(OpenAIResponsesOptions.$schema.jsonSchema()),
        {...union}..removeWhere((key, _) => _chatOnlyKeys.contains(key)),
      );
    });

    test('offers every union key except the chat-only ones', () {
      final full = OpenAIResponsesOptions(
        version: 'v',
        temperature: 1,
        topP: 1,
        maxTokens: 1,
        user: 'u',
        jsonMode: true,
        visualDetailLevel: 'low',
        reasoningEffort: 'low',
        verbosity: 'low',
        store: true,
        previousResponseId: 'resp_1',
        reasoningSummary: 'auto',
        strict: true,
        tools: [
          {'type': 'web_search'},
        ],
        timeout: 1,
      ).toJson();
      final union = _properties(OpenAIModelOptions.$schema.jsonSchema()).keys;
      expect(full.keys.toSet(), union.toSet().difference(_chatOnlyKeys));
    });
  });

  group('union schema', () {
    test('holds every chat option with the same schema', () {
      final chat = _properties(OpenAIChatOptions.$schema.jsonSchema());
      final union = _properties(OpenAIModelOptions.$schema.jsonSchema());
      for (final MapEntry(:key, :value) in chat.entries) {
        expect(union[key], value, reason: key);
      }
    });

    test('is what an OpenAI chat model advertises', () {
      final model =
          OpenAIPlugin(apiKey: 'k').resolve(.model, 'gpt-5.4-nano') as Model;
      expect(model.customOptions, same(OpenAIModelOptions.$schema));
    });

    test('is not what a provider without the Responses API advertises', () {
      final model =
          OpenAIPlugin(
                apiKey: 'k',
                provider: deepSeekProvider,
              ).resolve(.model, 'deepseek-chat')
              as Model;
      expect(model.customOptions, same(OpenAIChatOptions.$schema));
    });

    test('is what the listing advertises, once per model', () async {
      final listing = await OpenAIPlugin(
        apiKey: 'k',
        httpClient: responsesWire([], modelIds: ['gpt-5.4-nano', 'o3-pro']),
      ).list();
      final names = listing.map((m) => m.name).toList();
      expect(names.where((n) => n == 'openai/gpt-5.4-nano'), hasLength(1));
      expect(names.where((n) => n == 'openai/o3-pro'), hasLength(1));
      final nano = listing.firstWhere((m) => m.name == 'openai/gpt-5.4-nano');
      final options =
          (nano.metadata['model'] as Map)['customOptions']
              as Map<String, dynamic>;
      expect(_properties(options), contains('reasoningSummary'));
    });
  });
}
