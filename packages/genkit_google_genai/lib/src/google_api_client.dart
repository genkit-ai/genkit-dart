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

import 'package:genkit/plugin.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import 'antigravity.dart';
import 'api_client.dart';
import 'common_plugin.dart';
import 'generated/generativelanguage.dart' as gcl;
import 'known_models.dart';
import 'lyria.dart';
import 'model.dart';

@visibleForTesting
class GoogleGenAiPluginImpl extends CommonGoogleGenPlugin {
  String? apiKey;

  /// Root URL of the Gemini API.
  ///
  /// Defaults to `https://generativelanguage.googleapis.com/`.
  final String? baseUrl;

  /// The API version in request paths (default `v1beta`).
  final String? apiVersion;

  /// Headers added to every request (JS `customHeaders`). Naming one of the
  /// headers the plugin sets itself (`x-goog-api-key`, `x-goog-api-client`,
  /// `Api-Revision`, in any letter case) throws an [ArgumentError].
  final Map<String, String>? customHeaders;

  /// Whether each model API call gets an `httpRequest` trace span (JS
  /// `experimental_debugTraces`).
  final bool experimentalDebugTraces;

  /// Test-only HTTP transport. When set it replaces the API-key client for
  /// every request (any per-request `apiKey` option is ignored) and is never
  /// closed by the plugin; the caller owns its lifecycle.
  final http.Client? httpClient;

  /// The `store` used when a request doesn't set it; null when not set.
  /// Interactions models: whether interactions are stored (null = false).
  /// generateContent models: whether the server logs requests for the
  /// project (null = not sent, so the project's setting applies).
  @override
  final bool? store;

  GoogleGenAiPluginImpl({
    this.apiKey,
    this.baseUrl,
    this.apiVersion,
    this.customHeaders,
    this.experimentalDebugTraces = false,
    this.httpClient,
    this.store,
  }) {
    // JS leaves these out silently; throwing shows the mistake at startup
    // instead of in a debug span. The API client still leaves them out.
    for (final header in customHeaders?.keys ?? const <String>[]) {
      if (_pluginHeaders.contains(header.toLowerCase())) {
        // The header name, not the map: other values may be secrets.
        throw ArgumentError.value(
          header,
          'customHeaders',
          'The plugin sets this header itself',
        );
      }
    }
  }

  /// The headers the plugin sets itself (lower case), which
  /// [customHeaders] can't name.
  static const _pluginHeaders = {
    'x-goog-api-key',
    'x-goog-api-client',
    'api-revision',
  };

  @override
  String get name => 'googleai';

  @override
  final Map<String, ModelInfo> knownModels = knownGeminiModels;

  /// Known models pinned to generateContent stay there; every other name
  /// (newer, unlisted, `-latest` aliases) uses the Interactions API, as in
  /// the JS plugin.
  @override
  bool usesInteractions(String modelName) =>
      knownGeminiInteractions[modelName] ?? true;

  /// Routes Lyria and Antigravity names to their own models (as the JS
  /// googleAI resolver does); everything else is a Gemini model.
  @override
  Action? resolve(ActionType actionType, String name) {
    if (actionType == .model) {
      if (isLyriaModelName(name)) return createLyriaModel(this, name);
      if (isAntigravityModelName(name)) {
        return createAntigravityModel(this, name);
      }
    }
    return super.resolve(actionType, name);
  }

  @override
  bool get supportsGenerateContentStore => true;

  @override
  bool get supportsServiceTier => true;

  /// The Gemini API accepts `safety_settings` on interactions (lower case,
  /// no HARM_CATEGORY_ prefix; seen live Nov 2026), but not `block_none`:
  /// it's sent as `off`, which means the same.
  /// See https://ai.google.dev/gemini-api/docs/safety-settings
  @override
  bool get supportsInteractionSafetySettings => true;

  @override
  bool get interactionSafetyBlockNoneAsOff => true;

  @override
  Future<GenerativeLanguageBaseClient> getApiClient([String? requestApiKey]) =>
      _apiClient(apiKey: requestApiKey);

  /// Applies the request's `apiKey`, `baseUrl` and `apiVersion` (each wins
  /// over the plugin's when set, as in JS calculateRequestOptions). Without
  /// a `baseUrl` or `apiVersion` it's [getApiClient], so a subclass that
  /// overrides that keeps working.
  @override
  Future<GenerativeLanguageBaseClient> getApiClientForRequest(
    Map<String, dynamic>? config,
  ) {
    final options = config == null ? null : GeminiOptions.$schema.parse(config);
    final baseUrl = _nonEmpty(options?.baseUrl);
    final apiVersion = _nonEmpty(options?.apiVersion);
    if (baseUrl == null && apiVersion == null) {
      return getApiClient(options?.apiKey);
    }
    return _apiClient(
      apiKey: options?.apiKey,
      baseUrl: baseUrl,
      apiVersion: apiVersion,
    );
  }

  Future<GenerativeLanguageBaseClient> _apiClient({
    String? apiKey,
    String? baseUrl,
    String? apiVersion,
  }) async {
    final injected = httpClient;
    final url =
        _nonEmpty(baseUrl) ??
        _nonEmpty(this.baseUrl) ??
        'https://generativelanguage.googleapis.com/';
    final version =
        _nonEmpty(apiVersion) ?? _nonEmpty(this.apiVersion) ?? 'v1beta';
    return GenerativeLanguageBaseClient(
      baseUrl: url.endsWith('/') ? url : '$url/',
      apiUrlPrefix: '$version/',
      // An injected (test) transport is used without an API key.
      client: injected != null ? NonClosingClient(injected) : http.Client(),
      apiKey: injected != null
          ? null
          : resolveApiKey(_nonEmpty(apiKey) ?? this.apiKey),
      headers: customHeaders ?? const {},
      debugTraces: experimentalDebugTraces,
    );
  }

  @override
  Future<List<ActionMetadata<dynamic, dynamic, dynamic, dynamic>>>
  list() async {
    try {
      final service = await getApiClient();
      final gcl.ListModelsResponse modelsResponse;
      try {
        modelsResponse = await service.listModels(pageSize: 1000);
      } finally {
        service.client.close();
      }
      final discoveredNames = <String>{};
      final models = (modelsResponse.models ?? [])
          .where((model) {
            final modelName = model.name;
            if (modelName == null ||
                (!modelName.startsWith('models/gemini-') &&
                    !modelName.startsWith('models/gemma-')) ||
                isEmbedderModelName(modelName)) {
              return false;
            }
            // An absent list is no claim either way, so it admits the model
            // rather than excluding it: a field the API stops sending must not
            // empty the catalogue.
            final methods = model.supportedGenerationMethods;
            return methods?.contains('generateContent') ?? true;
          })
          .map((model) {
            final bareName = model.name!.split('/').last;
            discoveredNames.add(bareName);
            return modelMetadata(
              '$name/$bareName',
              customOptions: GeminiModelFamily.of(bareName).customOptions,
              info: modelInfoFor(bareName),
            );
          })
          .toList();

      final curated = curatedModelMetadata(discoveredNames: discoveredNames);

      // Lyria and Antigravity, without the ones marked deprecated (as in
      // JS) and without the ones that don't list generateContent: every
      // callable Lyria / Antigravity model lists it, while e.g.
      // `lyria-realtime-exp` only lists `bidiGenerateMusic` and can't be
      // called here (models.list, Nov 2026). JS doesn't check it yet. An
      // absent list admits the model, matching the Gemini filter above.
      final discoveredOthers = <String>{};
      final others = (modelsResponse.models ?? [])
          .where((model) {
            final bareName = model.name?.split('/').last;
            return bareName != null &&
                (isLyriaModelName(bareName) ||
                    isAntigravityModelName(bareName)) &&
                (model.supportedGenerationMethods?.contains(
                      'generateContent',
                    ) ??
                    true) &&
                !(model.description?.contains('deprecated') ?? false);
          })
          .map((model) {
            final bareName = model.name!.split('/').last;
            discoveredOthers.add(bareName);
            return _otherModelMetadata(bareName);
          })
          .toList();

      final discoveredEmbedders = <String>{};
      final embedders = (modelsResponse.models ?? [])
          .where(
            (model) =>
                model.name != null &&
                isEmbedderModelName(model.name!) &&
                // An absent list admits the embedder, matching the model
                // filter above.
                (model.supportedGenerationMethods?.contains('embedContent') ??
                    true) &&
                !(model.description?.toLowerCase().contains('deprecated') ??
                    false),
          )
          .map((model) {
            final bareName = model.name!.split('/').last;
            discoveredEmbedders.add(bareName);
            return _embedderMetadata(bareName);
          })
          .toList();
      return [
        ...models,
        ...curated,
        ...others,
        ..._curatedOtherModelMetadata(discovered: discoveredOthers),
        ...embedders,
        ..._curatedEmbedderMetadata(discovered: discoveredEmbedders),
      ];
    } catch (e, stack) {
      logger.warning('Failed to list models: $e', e, stack);
      return [
        ...curatedModelMetadata(),
        ..._curatedOtherModelMetadata(),
        ..._curatedEmbedderMetadata(),
      ];
    }
  }

  /// Metadata for the Lyria or Antigravity model [modelName].
  ActionMetadata<dynamic, dynamic, dynamic, dynamic> _otherModelMetadata(
    String modelName,
  ) => isLyriaModelName(modelName)
      ? modelMetadata(
          '$name/$modelName',
          customOptions: LyriaOptions.$schema,
          info: lyriaModelInfo(modelName),
        )
      : modelMetadata(
          '$name/$modelName',
          customOptions: AntigravityOptions.$schema,
          info: antigravityModelInfo(modelName),
        );

  /// Metadata for the curated Lyria and Antigravity models not in
  /// [discovered], so they stay listed when discovery omits them or fails.
  Iterable<ActionMetadata<dynamic, dynamic, dynamic, dynamic>>
  _curatedOtherModelMetadata({Set<String> discovered = const {}}) => [
    for (final modelName in [
      ...knownLyriaModels.keys,
      ...knownAntigravityModels.keys,
    ])
      if (!discovered.contains(modelName)) _otherModelMetadata(modelName),
  ];

  /// Embedder metadata for [embedderName], with the curated info (label,
  /// dimensions, accepted input) when it's a known embedder.
  ActionMetadata<dynamic, dynamic, dynamic, dynamic> _embedderMetadata(
    String embedderName,
  ) {
    final base = embedderMetadata('$name/$embedderName');
    final info = knownGeminiEmbedders[embedderName];
    if (info == null) return base;
    return ActionMetadata(
      name: base.name,
      description: base.description,
      actionType: base.actionType,
      metadata: {
        ...base.metadata,
        'model': {...(base.metadata['model'] as Map), ...info},
      },
    );
  }

  /// Metadata for the curated embedders not in [discovered], so they stay
  /// listed when discovery omits them or fails.
  Iterable<ActionMetadata<dynamic, dynamic, dynamic, dynamic>>
  _curatedEmbedderMetadata({Set<String> discovered = const {}}) => [
    for (final embedderName in knownGeminiEmbedders.keys)
      if (!discovered.contains(embedderName)) _embedderMetadata(embedderName),
  ];

  @override
  Embedder createEmbedder(String embedderName) {
    final info = knownGeminiEmbedders[embedderName];
    return Embedder(
      name: '$name/$embedderName',
      metadata: {
        'model': ?info == null ? null : {...info},
      },
      fn: (req, ctx) async {
        if (req.input.isEmpty) {
          return EmbedResponse(embeddings: []);
        }
        final service = await getApiClient();
        final disposeAbort = service.abortOn(ctx.cancel);
        try {
          final options = req.options != null
              ? GoogleGenAiEmbedderOptions.fromJson(req.options!)
              : null;
          return EmbedResponse(
            embeddings: await embedWithEmbedContent(
              service,
              embedderName: embedderName,
              docs: req.input,
              options: options,
            ),
          );
        } catch (e, stack) {
          // A cancellation carries the caller's token and reason; the
          // aborted request's error has neither.
          ctx.cancel?.throwIfCancelled();
          throw handleException(e, stack);
        } finally {
          disposeAbort();
          service.client.close();
        }
      },
    );
  }
}

/// [value], or null when it's null or empty (an empty option is not set).
String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;
