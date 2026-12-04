// Copyright 2025 Google LLC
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
import 'package:genkit_google_genai/common.dart';
import 'package:genkit_google_genai/genkit_google_genai.dart';
import 'package:genkit_google_genai/src/google_api_client.dart';
import 'package:genkit_google_genai/src/known_models.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'test_harness.dart';

/// Stands in for a plugin whose API key cannot be resolved.
class _UnconfiguredPlugin extends GoogleGenAiPluginImpl {
  @override
  Future<GenerativeLanguageBaseClient> getApiClient([
    String? requestApiKey,
  ]) async {
    throw GenkitException(
      'apiKey must be set to an API key',
      status: StatusCode.invalidArgument,
    );
  }
}

void main() {
  GoogleGenAiPluginImpl plugin({ListingClient? client}) =>
      GoogleGenAiPluginImpl(
        apiKey: 'test-key',
        httpClient: client ?? ListingClient(),
      );

  Map<String, dynamic> modelInfoOf(Action action) =>
      (action.metadata['model'] as Map).cast<String, dynamic>();

  group('known model resolution', () {
    for (final model in KnownGeminiModel.values) {
      test('${model.id} resolves with curated metadata', () {
        final action = plugin().resolve(.model, model.id) as Model;

        expect(action.customOptions, same(model.family.customOptions));
        final info = modelInfoOf(action);
        expect(info['label'], model.label);
        expect(info['stage'], model.stage.wireName);
        expect(
          (info['supports'] as Map).cast<String, dynamic>(),
          model.info.supports,
        );
      });
    }

    test('unknown model falls back to common metadata', () {
      final action = plugin().resolve(.model, 'gemini-unknown-model');

      expect(action, isNotNull);
      final info = modelInfoOf(action!);
      expect(info['supports'], commonModelInfo.supports);
      expect(info.containsKey('stage'), isFalse);
      expect(info['label'], 'googleai/gemini-unknown-model');
    });

    test('un-curated -tts name resolves with the TTS profile', () {
      final action =
          plugin().resolve(.model, 'gemini-future-preview-tts') as Model;

      expect(action.customOptions, same(GeminiTtsOptions.$schema));
      final info = modelInfoOf(action);
      expect(info['supports'], {
        'multiturn': false,
        'media': false,
        'tools': false,
        'toolChoice': false,
        'systemRole': false,
        'constrained': false,
        'output': ['media'],
      });
      expect(info.containsKey('stage'), isFalse);
    });
  });

  group('list', () {
    test('enriches discovered curated models', () async {
      final client = ListingClient(
        modelsResponse:
            '{"models": ['
            '{"name": "models/gemini-3.8-flash"}, '
            '{"name": "models/gemini-2.0-flash"}]}',
      );
      final actions = await plugin(client: client).list();
      final names = actions.map((a) => a.name).toList();

      expect(names, contains('googleai/gemini-3.8-flash'));

      final discovered = actions.firstWhere(
        (a) => a.name == 'googleai/gemini-3.8-flash',
      );
      final info = (discovered.metadata['model'] as Map)
          .cast<String, dynamic>();
      expect(info['label'], 'Gemini 3.8 Flash');
      expect(info['stage'], 'stable');
    });

    test('lists hidden models with their stage', () async {
      final actions = await plugin().list();

      for (final model in KnownGeminiModel.values.where((m) => m.hidden)) {
        final action = actions.firstWhere(
          (a) => a.name == 'googleai/${model.id}',
        );
        final info = (action.metadata['model'] as Map).cast<String, dynamic>();
        expect(info['label'], model.label, reason: model.id);
        expect(info['stage'], model.stage.wireName, reason: model.id);
      }
    });

    test('a discovered hidden model keeps its stage', () async {
      final client = ListingClient(
        modelsResponse: '{"models": [{"name": "models/gemini-2.5-pro"}]}',
      );
      final actions = await plugin(client: client).list();

      final discovered = actions.where(
        (a) => a.name == 'googleai/gemini-2.5-pro',
      );
      expect(discovered, hasLength(1));
      final info = (discovered.single.metadata['model'] as Map)
          .cast<String, dynamic>();
      expect(info['label'], 'Gemini 2.5 Pro');
      expect(info['stage'], 'deprecated');
    });

    test('gives a discovered un-curated -tts model the TTS profile', () async {
      final client = ListingClient(
        modelsResponse:
            '{"models": [{"name": "models/gemini-future-preview-tts"}]}',
      );
      final actions = await plugin(client: client).list();
      final discovered = actions.firstWhere(
        (a) => a.name == 'googleai/gemini-future-preview-tts',
      );

      final info = (discovered.metadata['model'] as Map)
          .cast<String, dynamic>();
      expect(info['supports'], geminiTtsSupports);
      expect(info.containsKey('stage'), isFalse);
      final options = (info['customOptions'] as Map).cast<String, dynamic>();
      expect(options['properties'], contains('speechConfig'));
    });

    test('appends curated models missing from discovery', () async {
      final actions = await plugin().list();
      final names = actions.map((a) => a.name).toList();

      expect(names, contains('googleai/gemini-2.0-flash'));
      expect(names, contains('googleai/text-embedding-004'));
      for (final model in KnownGeminiModel.values) {
        expect(names, contains('googleai/${model.id}'));
      }

      final curated = actions.firstWhere(
        (a) => a.name == 'googleai/gemini-3.8-flash',
      );
      final info = (curated.metadata['model'] as Map).cast<String, dynamic>();
      expect(info['label'], 'Gemini 3.8 Flash');
      expect(info['stage'], 'stable');
    });

    test('drops a discovered model that cannot generate content', () async {
      final client = ListingClient(
        modelsResponse:
            '{"models": ['
            '{"name": "models/gemini-3.5-flash", '
            '"supportedGenerationMethods": ["generateContent"]}, '
            '{"name": "models/gemini-embed-x", '
            '"supportedGenerationMethods": ["embedContent"]}]}',
      );
      final names = (await plugin(
        client: client,
      ).list()).map((a) => a.name).toList();

      expect(names, contains('googleai/gemini-3.5-flash'));
      expect(names, isNot(contains('googleai/gemini-embed-x')));
    });

    test('keeps a discovered model that reports no methods', () async {
      final client = ListingClient(
        modelsResponse: '{"models": [{"name": "models/gemini-mystery-x"}]}',
      );
      final names = (await plugin(
        client: client,
      ).list()).map((a) => a.name).toList();

      expect(names, contains('googleai/gemini-mystery-x'));
    });

    test('does not duplicate curated models returned by discovery', () async {
      final client = ListingClient(
        modelsResponse:
            '{"models": ['
            '{"name": "models/gemini-3.8-flash"}, '
            '{"name": "models/gemini-2.0-flash"}]}',
      );
      final actions = await plugin(client: client).list();
      final names = actions.map((a) => a.name).toList();

      expect(
        names.where((n) => n == 'googleai/gemini-3.8-flash'),
        hasLength(1),
      );
      for (final model in KnownGeminiModel.values) {
        expect(names, contains('googleai/${model.id}'));
      }
    });

    test('falls back to the curated catalog when discovery fails', () async {
      final client = ListingClient(
        listStatus: 500,
        modelsResponse: '{"error": {"message": "boom", "status": "INTERNAL"}}',
      );
      final actions = await plugin(client: client).list();
      final names = actions.map((a) => a.name).toList();

      for (final model in KnownGeminiModel.values) {
        expect(names, contains('googleai/${model.id}'));
      }
      // Only the curated embedders: nothing was discovered.
      expect(names.where((n) => n.contains('embedding')), [
        for (final embedder in KnownGeminiEmbedder.values)
          'googleai/${embedder.id}',
      ]);
      final curated = actions.firstWhere(
        (a) => a.name == 'googleai/gemini-3.8-flash',
      );
      final info = (curated.metadata['model'] as Map).cast<String, dynamic>();
      expect(info['label'], 'Gemini 3.8 Flash');
      expect(info['stage'], 'stable');
    });

    test(
      'falls back to the curated catalog when the client cannot be built',
      () async {
        final actions = await _UnconfiguredPlugin().list();
        final names = actions.map((a) => a.name).toList();

        for (final model in KnownGeminiModel.values) {
          expect(names, contains('googleai/${model.id}'));
        }
        // Only the curated embedders: nothing was discovered.
        expect(names.where((n) => n.contains('embedding')), [
          for (final embedder in KnownGeminiEmbedder.values)
            'googleai/${embedder.id}',
        ]);
      },
    );

    test('curated embedders carry their info, listed or resolved', () async {
      final actions = await plugin(client: ListingClient()).list();
      final listed = actions.firstWhere(
        (a) => a.name == 'googleai/gemini-embedding-2',
      );
      expect(listed.metadata['model'], {
        'label': 'Gemini Embedding 2',
        'dimensions': 3072,
        'supports': {
          'input': ['text', 'image', 'video'],
        },
      });

      final resolved = plugin().resolve(.embedder, 'gemini-embedding-001')!;
      final info = (resolved.metadata['model'] as Map).cast<String, dynamic>();
      expect(info['label'], 'Gemini Embedding 001');
      expect(info['dimensions'], 3072);

      // Other embedding names still resolve, without curated info.
      final other = plugin().resolve(.embedder, 'text-embedding-004')!;
      expect(
        (other.metadata['model'] as Map)['label'],
        'googleai/text-embedding-004',
      );
    });
  });

  group('injected client lifecycle', () {
    test('list does not close the injected client', () async {
      final client = ListingClient();

      await plugin(client: client).list();

      expect(client.closed, isFalse);
    });

    test('generate does not close the injected client', () async {
      final client = ListingClient();
      // A model pinned to generateContent (ListingClient serves that).
      final model = plugin(
        client: client,
      ).resolve(.model, 'gemini-3.1-flash-lite')!;

      await model.run(
        ModelRequest(
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: 'hello')],
            ),
          ],
        ),
      );

      expect(client.closed, isFalse);
    });

    test(
      'generate cancelled mid-request throws once the request returns',
      () async {
        final controller = CancellationController();
        final client = _CancellingClient(controller);
        final model = plugin(
          client: client,
        ).resolve(.model, 'gemini-3.1-flash-lite')!;

        await expectLater(
          model.run(
            ModelRequest(
              messages: [
                Message(
                  role: Role.user,
                  content: [TextPart(text: 'hello')],
                ),
              ],
            ),
            cancel: controller.token,
          ),
          throwsA(isA<CancelledException>()),
        );
        expect(client.closed, isFalse);
      },
    );

    test(
      'stream cancelled after the last chunk throws once the stream ends',
      () async {
        final controller = CancellationController();
        final client = _CancellingClient(controller);
        final model = plugin(
          client: client,
        ).resolve(.model, 'gemini-3.1-flash-lite')!;

        await expectLater(
          model.run(
            ModelRequest(
              messages: [
                Message(
                  role: Role.user,
                  content: [TextPart(text: 'hello')],
                ),
              ],
            ),
            onChunk: (_) => controller.cancel(),
            cancel: controller.token,
          ),
          throwsA(isA<CancelledException>()),
        );
        expect(client.closed, isFalse);
      },
    );

    test('embedder does not close the injected client', () async {
      final client = ListingClient();
      final embedder =
          plugin(client: client).resolve(.embedder, 'text-embedding-004')!
              as Action<EmbedRequest, EmbedResponse, void, void>;

      await embedder.run(
        EmbedRequest(
          input: [
            DocumentData(content: [TextPart(text: 'hello')]),
          ],
        ),
      );

      expect(client.closed, isFalse);
    });
  });

  group('handle refs', () {
    test('gemini builds a GeminiOptions ref for any name', () {
      final ref = googleAI.gemini('gemini-flash-latest');

      expect(ref.name, 'googleai/gemini-flash-latest');
      expect(ref.customOptions, same(GeminiOptions.$schema));
    });

    test('geminiTts builds a TTS ref for any name', () {
      final ref = googleAI.geminiTts('gemini-future-preview-tts');

      expect(ref.name, 'googleai/gemini-future-preview-tts');
      expect(ref.customOptions, same(GeminiTtsOptions.$schema));
    });

    test('family handles carry their options type', () {
      final refs = [
        (
          googleAI.geminiImage('gemini-nano-banana-2.1'),
          GeminiImageOptions.$schema,
        ),
        (
          googleAI.geminiVideo('gemini-omni-1.2-flash'),
          GeminiVideoOptions.$schema,
        ),
        (
          googleAI.geminiTranscribe('gemini-3.5-transcribe'),
          GeminiTranscribeOptions.$schema,
        ),
        (googleAI.lyria('lyria-3.5'), LyriaOptions.$schema),
        (
          googleAI.antigravity('antigravity-preview-09-2026'),
          AntigravityOptions.$schema,
        ),
      ];
      for (final (ref, schema) in refs) {
        expect(ref.customOptions, same(schema), reason: ref.name);
      }
      expect(refs.map((r) => r.$1.name), [
        'googleai/gemini-nano-banana-2.1',
        'googleai/gemini-omni-1.2-flash',
        'googleai/gemini-3.5-transcribe',
        'googleai/lyria-3.5',
        'googleai/antigravity-preview-09-2026',
      ]);
    });

    test('each handle names an action with the same options type', () {
      final plugin = GoogleGenAiPluginImpl(apiKey: 'test-key');
      final refs = [
        googleAI.gemini('gemini-3.8-flash'),
        googleAI.geminiTts('gemini-3.8-flash-tts'),
        googleAI.geminiImage('gemini-nano-banana-2.1'),
        googleAI.geminiVideo('gemini-omni-1.2-flash'),
        googleAI.geminiTranscribe('gemini-3.5-transcribe'),
        googleAI.lyria('lyria-3.5'),
        googleAI.antigravity('antigravity-preview-09-2026'),
      ];
      for (final ref in refs) {
        final bareName = ref.name.substring('googleai/'.length);
        final action = plugin.resolve(.model, bareName) as Model;
        expect(action.name, ref.name);
        expect(action.customOptions, same(ref.customOptions), reason: ref.name);
      }
    });
  });
}

/// Cancels [controller] while serving a generateContent request, and serves
/// streamGenerateContent as a single SSE chunk.
class _CancellingClient extends ListingClient {
  _CancellingClient(this.controller);

  final CancellationController controller;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.path.endsWith(':streamGenerateContent')) {
      return Future.value(
        http.StreamedResponse(
          Stream.value(
            utf8.encode(
              'data: {"candidates": [{"content": {"parts": [{"text": "hi"}], '
              '"role": "model"}, "finishReason": "STOP"}]}\n\n',
            ),
          ),
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      );
    }
    if (request.url.path.endsWith(':generateContent')) controller.cancel();
    return super.send(request);
  }
}
