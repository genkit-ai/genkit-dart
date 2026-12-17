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
import 'package:genkit_openai/src/openai_plugin.dart';
import 'package:genkit_openai/src/provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'responses_wire_client.dart';

void main() {
  late List<WireCall> calls;

  setUp(() => calls = []);

  Genkit genkit(GenkitPlugin Function(MockClient client) plugin) {
    final ai = Genkit(isDevEnv: false, plugins: [plugin(responsesWire(calls))]);
    addTearDown(ai.shutdown);
    return ai;
  }

  Future<GenerateResult<Object?>> run({
    required String model,
    Map<String, dynamic>? config,
    OpenAITransport? pluginTransport,
    String? baseUrl,
  }) {
    final ai = genkit(
      (client) => openAI(
        apiKey: 'test-key',
        httpClient: client,
        transport: pluginTransport,
        baseUrl: baseUrl,
      ),
    );
    return ai.generate(
      model: modelRef<Map<String, dynamic>>('openai/$model'),
      prompt: 'hi',
      config: config,
    );
  }

  Future<String> pathFor({
    required String model,
    Map<String, dynamic>? config,
    OpenAITransport? pluginTransport,
    String? baseUrl,
  }) async {
    await run(
      model: model,
      config: config,
      pluginTransport: pluginTransport,
      baseUrl: baseUrl,
    );
    return calls.single.path.split('/').last;
  }

  Future<List<String>> listed(String baseUrl) async {
    final listing = await OpenAIPlugin(
      apiKey: 'test-key',
      httpClient: responsesWire(calls, modelIds: ['gpt-5.3-codex']),
      baseUrl: baseUrl,
    ).list();
    return [for (final action in listing) action.name];
  }

  group('transport resolution', () {
    final cases = <(String, Map<String, dynamic>?, OpenAITransport?, String)>[
      // Model default.
      ('o3-pro', null, null, 'responses'),
      ('o3-pro-2025-06-10', null, null, 'responses'),
      ('gpt-5.3-codex', null, null, 'responses'),
      ('gpt-5.4-nano', null, null, 'completions'),
      // Plugin option over the model.
      ('gpt-5.4-nano', null, OpenAITransport.responses, 'responses'),
      ('o3-pro', null, OpenAITransport.chatCompletions, 'completions'),
      // Request over both.
      (
        'gpt-5.4-nano',
        {'transport': 'chat_completions'},
        OpenAITransport.responses,
        'completions',
      ),
      ('gpt-5.4-nano', {'transport': 'responses'}, null, 'responses'),
      ('o3-pro', {'transport': 'chat_completions'}, null, 'completions'),
    ];
    for (final (model, config, plugin, path) in cases) {
      test('$model, config $config, plugin $plugin -> $path', () async {
        expect(
          await pathFor(model: model, config: config, pluginTransport: plugin),
          path,
        );
      });
    }

    test('version names the model that decides', () async {
      expect(
        await pathFor(model: 'gpt-5.4', config: {'version': 'o3-pro'}),
        'responses',
      );
      expect(calls.single.body['model'], 'o3-pro');
    });

    test('another host defaults to chat, and takes an explicit value', () {
      const gateway = 'https://gateway.example.com/v1';
      expect(
        pathFor(model: 'o3-pro', baseUrl: gateway),
        completion('completions'),
      );
    });

    for (final host in [
      'eu.api.openai.com',
      'us.api.openai.com',
      'au.api.openai.com',
      'jp.api.openai.com',
    ]) {
      test('the regional host $host keeps the model default', () async {
        expect(
          await pathFor(model: 'o3-pro', baseUrl: 'https://$host/v1'),
          'responses',
        );
      });

      test('the regional host $host lists a codex model', () async {
        expect(
          await listed('https://$host/v1'),
          contains('openai/gpt-5.3-codex'),
        );
      });
    }

    for (final host in [
      'evil-api.openai.com',
      'notapi.openai.com',
      'api.openai.com.example.com',
      'au.api.openai.com.example.com',
    ]) {
      test('a look-alike host $host defaults to chat', () async {
        expect(
          await pathFor(model: 'o3-pro', baseUrl: 'https://$host/v1'),
          'completions',
        );
      });

      test('a look-alike host $host hides a codex model', () async {
        expect(
          await listed('https://$host/v1'),
          isNot(contains('openai/gpt-5.3-codex')),
        );
      });
    }

    test('a fine-tuned model routes like its base', () async {
      expect(await pathFor(model: 'ft:o3-pro:acme:custom:abc123'), 'responses');
      calls.clear();
      expect(
        await pathFor(model: 'ft:gpt-5.4-nano:acme:custom:abc123'),
        'completions',
      );
    });

    test('another host serves responses when asked', () async {
      expect(
        await pathFor(
          model: 'o3-pro',
          baseUrl: 'https://gateway.example.com/v1',
          config: {'transport': 'responses'},
        ),
        'responses',
      );
    });

    for (final value in ['Responses', 'chat', 1]) {
      test('rejects the near-miss value $value', () {
        expect(
          run(model: 'gpt-5.4-nano', config: {'transport': value}),
          completion(
            failedWith(StatusCode.invalidArgument, contains('"$value"')),
          ),
        );
      });
    }

    test('transport never reaches the chat completions wire', () async {
      await pathFor(
        model: 'gpt-5.4-nano',
        config: {'transport': 'chat_completions'},
      );
      expect(calls.single.body, isNot(contains('transport')));
    });
  });

  group('providers without the Responses API', () {
    final plugins = <String, GenkitPlugin Function(MockClient)>{
      'deepseek': (c) => deepSeek(apiKey: 'k', httpClient: c),
      'xai': (c) => xAI(apiKey: 'k', httpClient: c),
      'mistral': (c) => mistral(apiKey: 'k', httpClient: c),
    };
    for (final MapEntry(key: name, value: plugin) in plugins.entries) {
      test('$name refuses transport: responses', () async {
        final ai = genkit(plugin);
        expect(
          await ai.generate(
            model: modelRef<Map<String, dynamic>>('$name/some-model'),
            prompt: 'hi',
            config: {'transport': 'responses'},
          ),
          failedWith(
            StatusCode.invalidArgument,
            contains('does not support the Responses API'),
          ),
        );
        expect(calls, isEmpty);
      });

      test('$name refuses a near-miss value too', () {
        final ai = genkit(plugin);
        expect(
          ai.generate(
            model: modelRef<Map<String, dynamic>>('$name/some-model'),
            prompt: 'hi',
            config: {'transport': 'Responses'},
          ),
          completion(failedWith(StatusCode.invalidArgument)),
        );
      });
    }
  });

  group('responsesModel', () {
    Future<void> generate(OpenAIResponsesOptions? config) async {
      final ai = genkit((c) => openAI(apiKey: 'test-key', httpClient: c));
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
        config: config,
      );
    }

    test('pins responses with no config', () async {
      await generate(null);
      expect(calls.single.path, endsWith('/responses'));
    });

    test('pins responses with a request config', () async {
      await generate(OpenAIResponsesOptions(temperature: 0));
      expect(calls.single.path, endsWith('/responses'));
      expect(calls.single.body['temperature'], 0);
    });

    test('an explicit chat_completions still wins', () async {
      await generate(OpenAIResponsesOptions(transport: 'chat_completions'));
      expect(calls.single.path, endsWith('/chat/completions'));
    });
  });

  group('Responses-only keys on chat_completions', () {
    for (final (key, value) in [
      ('previousResponseId', 'resp_1'),
      ('reasoningSummary', 'auto'),
      (
        'tools',
        [
          {'type': 'web_search'},
        ],
      ),
    ]) {
      test('$key is refused', () async {
        expect(
          await run(
            model: 'gpt-5.4-nano',
            config: {'transport': 'chat_completions', key: value},
          ),
          failedWith(
            StatusCode.invalidArgument,
            allOf(contains(key), contains('chat_completions')),
          ),
        );
        expect(calls, isEmpty);
      });

      test('$key set to null is not refused', () async {
        await run(
          model: 'gpt-5.4-nano',
          config: {'transport': 'chat_completions', key: null},
        );
        expect(calls.single.path, endsWith('/chat/completions'));
      });
    }

    test('an empty previousResponseId is not refused', () async {
      await run(
        model: 'gpt-5.4-nano',
        config: {'transport': 'chat_completions', 'previousResponseId': ''},
      );
      expect(calls.single.path, endsWith('/chat/completions'));
    });

    test('an empty tools list is not refused or sent', () async {
      await run(
        model: 'gpt-5.4-nano',
        config: {'transport': 'chat_completions', 'tools': []},
      );
      expect(calls.single.path, endsWith('/chat/completions'));
      expect(calls.single.body, isNot(contains('tools')));
    });
  });

  group('Responses keys with a chat meaning on chat_completions', () {
    late List<String> warnings;

    setUp(() {
      warnings = [];
      final sub = Logger.root.onRecord
          .where((r) => r.level == Level.WARNING)
          .listen((r) => warnings.add(r.message));
      addTearDown(sub.cancel);
    });

    for (final (key, value) in [
      ('store', true),
      ('strict', true),
      ('timeout', 1000),
    ]) {
      test('$key is not sent, with a warning', () async {
        final response = await run(
          model: 'gpt-5.4-nano',
          config: {'transport': 'chat_completions', key: value},
        );
        expect(response.text, isNotEmpty);
        expect(calls.single.path, endsWith('/chat/completions'));
        expect(calls.single.body, isNot(contains(key)));
        expect(warnings.single, contains(key));
      });

      test('$key on responses gives no warning', () async {
        await run(
          model: 'gpt-5.4-nano',
          config: {'transport': 'responses', key: value},
        );
        expect(calls.single.path, endsWith('/responses'));
        expect(warnings, isEmpty);
      });
    }

    test('set to null give no warning', () async {
      await run(
        model: 'gpt-5.4-nano',
        config: {'store': null, 'strict': null, 'timeout': null},
      );
      expect(calls.single.path, endsWith('/chat/completions'));
      expect(warnings, isEmpty);
    });
  });

  test('the plugin option refuses responses for a provider without it', () {
    expect(
      () => OpenAIPlugin(
        apiKey: 'k',
        provider: deepSeekProvider,
        transport: OpenAITransport.responses,
      ),
      throwsA(
        isA<GenkitException>().having(
          (e) => e.status,
          'status',
          StatusCode.invalidArgument,
        ),
      ),
    );
  });

  test('a network error reads the same on both transports', () async {
    final ai = Genkit(
      isDevEnv: false,
      plugins: [
        openAI(
          apiKey: 'test-key',
          httpClient: MockClient(
            (_) async => throw http.ClientException('connection refused'),
          ),
        ),
      ],
    );
    addTearDown(ai.shutdown);
    for (final transport in ['chat_completions', 'responses']) {
      final response = await ai.generate(
        model: modelRef<Map<String, dynamic>>('openai/gpt-5.4-nano'),
        prompt: 'hi',
        config: {'transport': transport},
      );
      expect(
        response.error?.message,
        startsWith('OpenAI API error: ClientException: connection refused'),
        reason: transport,
      );
    }
  });
}
