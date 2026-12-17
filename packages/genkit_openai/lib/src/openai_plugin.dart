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
import 'dart:typed_data';

import 'package:genkit/plugin.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:openai_dart/openai_dart.dart' as sdk;
import 'package:schemantic/schemantic.dart';

import '../genkit_openai.dart';
import 'chat.dart' as chat;
import 'chat_body_client.dart';
import 'converters.dart';
import 'embed.dart' as embed;
// The compat variants and the embedder metadata are intentionally not part of
// the public surface.
import 'known_embedders.dart' show compatEmbedderInfo, embedderInfoFor;
import 'provider.dart';
import 'responses_client.dart';
import 'responses_model.dart';
import 'responses_models.dart';
import 'responses_options.dart';
import 'schema_root.dart';
import 'speech.dart' as speech;
import 'transcription.dart' as transcription;
import 'utils.dart';

final _logger = Logger('genkit_openai');

/// Core Genkit plugin implementation for OpenAI-compatible APIs.
///
/// Registers nothing up front beyond [customModels]: [resolve] builds a model
/// or an embedder on demand for any id. Discovery runs in [list], against
/// whichever host [baseUrl] names, and returns metadata rather than registered
/// actions.
class OpenAIPlugin extends GenkitPlugin {
  /// Base URL used when the plugin was not given one.
  static const String _defaultBaseUrl = 'https://api.openai.com/v1';

  final String _pluginName;

  @override
  String get name => _pluginName;

  /// The static API key used to authenticate requests.
  final String? apiKey;

  /// An asynchronous callback that returns the API key on each request.
  final OpenAIApiKeyProvider? apiKeyProvider;

  /// Custom base URL for OpenAI-compatible APIs (e.g. Groq, DeepSeek).
  ///
  /// Streaming requests always send `stream_options.include_usage`; endpoints
  /// that reject unknown stream options will refuse streaming calls.
  final String? baseUrl;

  /// Additional models to register beyond those discovered from the API.
  final List<CustomModelDefinition> customModels;

  /// Whether [baseUrl] names the provider's own host.
  ///
  /// What decides whether the provider's catalog and deployment details apply.
  /// Not the same question as `baseUrl == null` once a provider carries a
  /// default: DeepSeek always has a baseUrl, and it is still DeepSeek.
  ///
  /// Only the host is compared, so naming a host's own URL explicitly - as a
  /// caller pinning it, or running two instances side by side, reasonably
  /// might - is not mistaken for a compat backend, and neither a path, a port
  /// nor a trailing slash changes the answer. Azure's `*.openai.azure.com` is
  /// a different API and deliberately does not match.
  final bool _ownHost;

  /// Capability metadata the last successful discovery read from the host's
  /// `GET /models` entries, by model id. See [OpenAIProvider.infoFromListing].
  final _listedInfo = <String, ModelInfo>{};

  /// Extra HTTP headers sent with every request.
  final Map<String, String>? headers;

  /// Optional HTTP client for dependency injection and testing.
  final http.Client? httpClient;

  /// Looks up an environment variable, for the API key fallback.
  ///
  /// Injectable so a test can run against a known-empty environment: the
  /// package's own suite needs `OPENAI_API_KEY` exported for
  /// `integration_test.dart`, which would otherwise make the no-key tests
  /// pass or fail depending on the developer's shell.
  @visibleForTesting
  final String? Function(String name) configVar;

  /// The host dialect this instance speaks.
  ///
  /// Carries the differences the plugin cannot avoid having an opinion about -
  /// the key it reads, the catalog it describes models from, and the couple of
  /// request fields hosts spell differently. See [OpenAIProvider].
  final OpenAIProvider provider;

  /// The transport for a chat model request whose config names none, or null
  /// to let the model decide. See [resolveTransport].
  final OpenAITransport? _defaultTransport;

  /// Whether the curated Responses data applies: the provider serves the
  /// Responses API and [baseUrl] dials OpenAI. See [isOpenAIHost].
  final bool _responsesHost;

  /// Creates an [OpenAIPlugin].
  ///
  /// Provide either [apiKey] or [apiKeyProvider], but not both. `transport`
  /// is the default for every chat model request that does not set its own;
  /// `responses` needs a [provider] that serves the Responses API.
  OpenAIPlugin({
    String? name,
    this.apiKey,
    this.apiKeyProvider,
    String? baseUrl,
    this.customModels = const [],
    this.headers,
    this.httpClient,
    this.configVar = getConfigVar,
    OpenAIProvider? provider,
    OpenAITransport? transport,
  }) : provider = provider ?? openAIProvider,
       _defaultTransport = transport,
       _pluginName = name ?? (provider ?? openAIProvider).defaultNamespace,
       baseUrl = baseUrl ?? (provider ?? openAIProvider).defaultBaseUrl,
       _ownHost = _isOwnHost(baseUrl, provider ?? openAIProvider),
       _responsesHost =
           (provider ?? openAIProvider).supportsResponses &&
           (baseUrl == null ||
               isOpenAIHost(Uri.tryParse(baseUrl)?.host ?? '')) {
    final name = _pluginName;
    if (name.isEmpty || name.contains('/')) {
      throw GenkitException(
        'Plugin name must be non-empty and must not contain "/". Got: "$name"',
        status: StatusCode.invalidArgument,
      );
    }
    if (apiKey != null && apiKeyProvider != null) {
      throw GenkitException(
        'Provide either apiKey or apiKeyProvider, not both.',
        status: StatusCode.invalidArgument,
      );
    }
    if (transport == OpenAITransport.responses &&
        !this.provider.supportsResponses) {
      throw _noResponsesApi();
    }
  }

  /// Whether [baseUrl] dials [provider]'s own host. See [_ownHost].
  static bool _isOwnHost(String? baseUrl, OpenAIProvider provider) {
    if (baseUrl == null) return true;
    final dialled = Uri.tryParse(baseUrl)?.host;
    if (dialled == null || dialled.isEmpty) return false;
    final ownHosts = provider.ownHosts;
    if (ownHosts != null) return ownHosts.contains(dialled);
    final own = provider.defaultBaseUrl == null
        ? _openAIHost
        : Uri.tryParse(provider.defaultBaseUrl!)?.host;
    return dialled == own;
  }

  /// Registers actions that need neither network access nor a key.
  ///
  /// Deliberately does no I/O. A throw here is not cached and is not caught
  /// per-plugin, so it fails every `listActions()` call for the whole
  /// registry - taking down the Dev UI, `/api/__health` included. Model
  /// discovery belongs in [list], where a failure degrades instead.
  ///
  /// Models are not registered up front: [resolve] builds them on demand for
  /// any id, so nothing is lost by staying offline here.
  @override
  Future<List<Action>> init() async => [
    for (final model in customModels)
      // A custom speech or transcription model has to be routed here as well
      // as in resolve(): the registry prefers an eager registration, so a name
      // registered as chat would never reach resolve() to be corrected.
      _createForKind(
        model.name,
        model.info,
        _kindOf(model.name, info: model.info, declared: model.kind),
      ),
  ];

  /// Fetches the host's `GET /models` listing.
  ///
  /// Each entry's raw JSON is kept alongside its id when the provider reads
  /// more of the listing than the id - see [OpenAIProvider.chatFromListing].
  /// The raw body is read off the wire on its way to the SDK.
  Future<List<({String id, Map<String, dynamic>? listing})>>
  _fetchAvailableModels(_ResolvedClientConfig resolvedConfig) async {
    final capture = provider.chatFromListing == null
        ? null
        : _ListingCapture(httpClient ?? http.Client());
    final client = sdk.OpenAIClient.withApiKey(
      resolvedConfig.apiKey,
      baseUrl: resolvedConfig.baseUrl,
      defaultHeaders: resolvedConfig.headers,
      httpClient: capture ?? httpClient,
    );

    try {
      final response = await client.models.list();
      final listings = capture?.listings ?? const {};
      return [
        for (final model in response.data)
          (id: model.id, listing: listings[model.id]),
      ];
    } finally {
      if (httpClient == null) {
        client.close();
        capture?.close();
      }
    }
  }

  Future<_ResolvedClientConfig> _resolveClientConfig() async {
    final config = await _resolveClientConfigOrNull();
    if (config == null) {
      throw GenkitException(
        '[$_pluginName] API key is required. Provide it via apiKey or apiKeyProvider '
        'in the plugin constructor, or set the ${provider.apiKeyEnvVar} '
        'environment variable.',
        status: StatusCode.invalidArgument,
      );
    }
    return config;
  }

  /// Resolves the API key from, in order: [apiKeyProvider], [apiKey], then the
  /// `OPENAI_API_KEY` environment variable.
  ///
  /// Reads through [configVar] — `getConfigVar` by default — rather than
  /// `Platform.environment`, so the plugin stays usable on web and wasm,
  /// matching `genkit_google_genai`.
  Future<String?> _resolveApiKey() async {
    final configuredApiKeyProvider = apiKeyProvider;
    if (configuredApiKeyProvider != null) {
      return await configuredApiKeyProvider();
    }
    // A blank apiKey is treated as absent rather than short-circuiting the
    // fallback, so `apiKey: ''` still finds the environment variable.
    final configured = apiKey?.trim();
    if (configured != null && configured.isNotEmpty) return configured;
    final fromEnv = configVar(provider.apiKeyEnvVar)?.trim();
    return (fromEnv != null && fromEnv.isNotEmpty) ? fromEnv : null;
  }

  /// Client config for discovery, or null when no key is available.
  ///
  /// Lets [list] skip a request it knows would 401, without duplicating the
  /// key resolution that [_resolveClientConfig] does - notably without
  /// invoking [apiKeyProvider] twice for a single listing, which for a
  /// provider that mints a token per call would double its cost.
  Future<_ResolvedClientConfig?> _resolveClientConfigOrNull() async {
    final configuredApiKey = await _resolveApiKey();
    if (configuredApiKey == null || configuredApiKey.trim().isEmpty) {
      return null;
    }
    return _ResolvedClientConfig(
      apiKey: configuredApiKey.trim(),
      baseUrl: _wireBaseUrl,
      headers: headers,
    );
  }

  /// [baseUrl] as it goes on the wire.
  ///
  /// The provider's own host, spelt without a path, gets the provider's
  /// documented one: `_ownHost` compares hosts, so `https://api.x.ai` counts
  /// as xAI, but the SDK sends the string as given and xAI serves `/v1` only,
  /// so it would 404 on every request. A spelling that names a path - `/v1`,
  /// DeepSeek's `/beta` - is sent exactly as written, as is any host we do
  /// not recognise: the caller may well mean that path.
  ///
  /// The host itself is kept, so a provider with several own hosts - Mistral's
  /// regional ones - is dialled on the one the caller named. OpenAI has no
  /// default of its own here, so a path-less `https://api.openai.com` goes
  /// out as null and gets the SDK's default, which carries `/v1`.
  String? get _wireBaseUrl {
    final url = baseUrl;
    if (!_ownHost || url == null) return url;
    final parsed = Uri.tryParse(url);
    final path = parsed?.path ?? '';
    if (parsed == null || (path.isNotEmpty && path != '/')) return url;
    final defaultUrl = provider.defaultBaseUrl;
    if (defaultUrl == null) return null;
    return parsed.replace(path: Uri.parse(defaultUrl).path).toString();
  }

  /// Lists the plugin's models and embedders, enriching the curated catalogs
  /// with whatever `GET /models` reports.
  ///
  /// Discovery is best-effort. Any failure - offline, bad key, a compatible
  /// host that does not serve `/models` - degrades to the curated catalog with
  /// a logged warning rather than throwing, so the Dev UI keeps working. A
  /// misconfigured key still fails loudly at generate time.
  @override
  Future<List<ActionMetadata<dynamic, dynamic, dynamic, dynamic>>>
  list() async {
    final discovered = <String>{};
    final discoveredEmbedders = <String>{};
    final discoveredSpeech = <String>{};
    final discoveredTranscription = <String>{};
    final listedInfo = <String, ModelInfo>{};

    // Key resolution is inside the try on purpose: an apiKeyProvider that
    // throws must degrade like any other discovery failure, not take the
    // catalog down with it.
    try {
      // A keyless request is a guaranteed 401, so don't spend it.
      final config = await _resolveClientConfigOrNull();
      if (config != null) {
        for (final (id: modelId, :listing) in await _fetchAvailableModels(
          config,
        )) {
          // The host's own word on what an entry is wins over every name
          // rule below: Mistral lists `voxtral-mini-tts-latest`, which reads
          // like a speech model, as a model chat completions cannot serve.
          final servesChat = listing == null
              ? null
              : provider.chatFromListing?.call(listing);
          if (servesChat == true) {
            discovered.add(modelId);
            final info = provider.infoFromListing?.call(modelId, listing!);
            if (info != null) listedInfo[modelId] = info;
            continue;
          }
          if (servesChat == false) {
            if (getModelType(modelId) == 'embedding') {
              discoveredEmbedders.add(modelId);
            }
            continue;
          }
          // Ahead of the name rules, which call codex models code and hide
          // the `-pro` tiers: the plugin routes these to the Responses API.
          if (_responsesHost &&
              matchesCuratedModel(responsesOnlyModels, modelId)) {
            discovered.add(modelId);
            continue;
          }
          if (speech.isSpeechModel(modelId)) {
            discoveredSpeech.add(modelId);
            continue;
          }
          if (transcription.isTranscriptionModel(modelId)) {
            discoveredTranscription.add(modelId);
            continue;
          }
          final modelType = getModelType(modelId);
          if (modelType == 'embedding') {
            discoveredEmbedders.add(modelId);
            continue;
          }
          if (modelType != 'chat' && modelType != 'unknown') {
            continue;
          }
          // Listed by the host, but not served by chat completions - which is
          // the only thing this plugin speaks. Only on the provider's own
          // host: the rule describes that host's catalog, and a gateway may
          // well serve a name matching it.
          if (_ownHost && !provider.servesModel(modelId)) {
            continue;
          }
          discovered.add(modelId);
        }
      }
      _listedInfo
        ..clear()
        ..addAll(listedInfo);
    } catch (e, stackTrace) {
      _logger.warning(
        'Failed to list models from $_pluginName; '
        'falling back to the curated catalog: $e',
        e,
        stackTrace,
      );
    }

    // Curated models are listed even when discovery omits them, and custom
    // models are always listed - they need no discovery to be valid.
    //
    // The curated catalog is an OpenAI catalog, so it is withheld once a
    // baseUrl points at another host: a Groq or DeepSeek backend listing
    // `groq/gpt-5.5` and `groq/o3` offers the Dev UI a page of models that
    // host will 404 on. Compat backends are left with whatever `GET /models`
    // reports plus their own `models:`, and - as ever - resolve() still serves
    // any id named explicitly, so nothing becomes unreachable.
    final infoOverrides = {
      for (final model in customModels)
        if (model.info != null) model.name: model.info!,
    };

    final customSpeech = customModels
        .where(
          (m) =>
              _kindOf(m.name, info: m.info, declared: m.kind) ==
              OpenAIModelKind.speech,
        )
        .map((m) => m.name)
        .toSet();

    final customTranscription = customModels
        .where(
          (m) =>
              _kindOf(m.name, info: m.info, declared: m.kind) ==
              OpenAIModelKind.transcription,
        )
        .map((m) => m.name)
        .toSet();

    final ids = <String>{
      ...discovered,
      if (_ownHost) ...provider.catalogIds,
      ...customModels.map((m) => m.name),
    };

    // Embedders follow the same rule for the same reason: discovery when
    // there is any, plus the curated catalog when the host is OpenAI itself.
    final embedderIds = <String>{
      ...discoveredEmbedders,
      if (_ownHost) ...provider.embedderIds,
    };

    // The curated speech ids are withheld from another host for the same
    // reason the chat catalog is: `GET /models` rarely lists them, but that is
    // no reason to offer a Groq-shaped backend three OpenAI ids it will 404
    // on. From the provider, so a host with no `/audio/speech` at all - as
    // DeepSeek has none - offers nothing rather than OpenAI's list.
    final speechIds = <String>{
      ...discoveredSpeech,
      if (_ownHost) ...provider.speechIds,
      ...customSpeech,
    };

    // Transcription models follow the speech rule exactly: discovery, the
    // curated ids on the provider's own host, and whatever the caller
    // declared.
    final transcriptionIds = <String>{
      ...discoveredTranscription,
      if (_ownHost) ...provider.transcriptionIds,
      ...customTranscription,
    };

    // A model belongs to exactly one listing. Discovery does not know about a
    // caller's `models:` declaration, so a custom speech model the host also
    // advertises would otherwise be listed twice - once with the chat options
    // schema and once with the speech one - and which a consumer saw would
    // come down to ordering.
    ids.removeAll(speechIds);
    ids.removeAll(transcriptionIds);

    return [
      for (final id in ids)
        modelMetadata(
          '$_pluginName/$id',
          info: infoOverrides[id] ?? _listedInfo[id] ?? _infoFor(id),
          customOptions: _chatModelOptionsSchema,
        ),
      for (final id in speechIds) _speechModelMetadata(id, infoOverrides[id]),
      for (final id in transcriptionIds)
        _transcriptionModelMetadata(id, infoOverrides[id]),
      for (final id in embedderIds) _embedderMetadata(id),
    ];
  }

  /// Listing metadata for the embedder [embedderName].
  ///
  /// Built from `embedderMetadata` rather than replacing it, so the label,
  /// description and options schema stay whatever core writes, and the
  /// curated entry only adds to them. The input and output schemas are named
  /// explicitly the way `genkit_vertexai` does; core's helper omits them.
  ActionMetadata<dynamic, dynamic, dynamic, dynamic> _embedderMetadata(
    String embedderName,
  ) {
    final base = embedderMetadata(
      '$_pluginName/$embedderName',
      customOptions: embed.embedderOptionsSchema(),
    );
    final metadata = {...base.metadata};
    metadata['model'] = <String, dynamic>{
      ...(metadata['model'] as Map).cast<String, dynamic>(),
      ..._embedderInfoFor(embedderName),
    };

    return ActionMetadata(
      name: base.name,
      description: base.description,
      actionType: base.actionType,
      inputSchema: EmbedRequest.$schema,
      outputSchema: EmbedResponse.$schema,
      metadata: metadata,
    );
  }

  /// Capability metadata for [modelName] on this plugin instance.
  ///
  /// A compat backend keeps the curated capabilities: a proxy serving
  /// `gpt-5-search-api` is serving that model, and calling it multimodal would
  /// invite image parts it rejects. It does not keep OpenAI's deployment
  /// details. See `compatModelInfo` in `known_models.dart`.
  ModelInfo _infoFor(String modelName) =>
      provider.infoFor(modelName, compat: !_ownHost);

  /// Embedder metadata for [embedderName] on this plugin instance, split the
  /// same way [_infoFor] splits a model's.
  Map<String, dynamic> _embedderInfoFor(String embedderName) {
    final providerInfo = provider.embedderInfoFor;
    if (providerInfo != null) {
      return providerInfo(embedderName, compat: !_ownHost);
    }
    return _ownHost
        ? embedderInfoFor(embedderName)
        : compatEmbedderInfo(embedderName);
  }

  @override
  Action? resolve(ActionType actionType, String name) {
    if (actionType == .model) {
      final declared = _customModelFor(name);
      final info = declared?.info;
      return _createForKind(
        name,
        info,
        _kindOf(name, info: info, declared: declared?.kind),
      );
    }
    // A provider with no embeddings API declines the lookup rather than
    // building an embedder whose every call would 404.
    if (actionType == .embedder && provider.embedderIds.isNotEmpty) {
      return _createEmbedder(name);
    }
    return null;
  }

  /// Builds the model for [kind], the one place a kind maps to an API.
  Model _createForKind(String name, ModelInfo? info, OpenAIModelKind kind) =>
      switch (kind) {
        OpenAIModelKind.chat => _createModel(name, info),
        OpenAIModelKind.speech => _createSpeechModel(name, info),
        OpenAIModelKind.transcription => _createTranscriptionModel(name, info),
        // OpenAIModelKind is a class, so the compiler cannot check this switch
        // is exhaustive: fail loudly rather than quietly serving a new kind
        // through chat completions.
        _ => throw StateError('Unhandled $kind for model "$name"'),
      };

  /// The caller's declaration for [modelName], if they registered one.
  CustomModelDefinition? _customModelFor(String modelName) {
    for (final model in customModels) {
      if (model.name == modelName) {
        return model;
      }
    }
    return null;
  }

  /// Which API serves [modelName].
  ///
  /// A [declared] kind wins: it is the caller naming the API outright, which
  /// is the only thing that can classify a compatible provider's model whose
  /// name follows no OpenAI convention. Capability metadata cannot stand in
  /// for it on the input side - `supports: {'media': true}` describes a vision
  /// chat model as readily as a transcription one - so only the output side,
  /// where `output: ['media']` says "this returns audio and nothing else",
  /// still classifies by [info].
  ///
  /// The name heuristics only speak for a provider that serves the endpoint
  /// they point at. A host with no `/audio/transcriptions` gets chat for a
  /// name that merely reads like one, since the alternative is an action whose
  /// every call 404s. A [declared] kind still wins - the caller knows their
  /// host better than this does.
  OpenAIModelKind _kindOf(
    String modelName, {
    ModelInfo? info,
    OpenAIModelKind? declared,
  }) {
    if (declared != null) return declared;
    if (provider.speechIds.isNotEmpty &&
        (speech.isSpeechModel(modelName) || speech.declaresMediaOutput(info))) {
      return OpenAIModelKind.speech;
    }
    if (provider.transcriptionIds.isNotEmpty &&
        transcription.isTranscriptionModel(modelName)) {
      return OpenAIModelKind.transcription;
    }
    return OpenAIModelKind.chat;
  }

  ActionMetadata<dynamic, dynamic, dynamic, dynamic> _speechModelMetadata(
    String modelId, [
    ModelInfo? info,
  ]) {
    return modelMetadata(
      '$_pluginName/$modelId',
      info: info ?? speech.speechModelInfo(modelId, compat: !_ownHost),
      customOptions: speech.speechModelOptionsSchema(),
    );
  }

  ActionMetadata<dynamic, dynamic, dynamic, dynamic>
  _transcriptionModelMetadata(String modelId, [ModelInfo? info]) {
    return modelMetadata(
      '$_pluginName/$modelId',
      info:
          info ??
          transcription.transcriptionModelInfo(modelId, compat: !_ownHost),
      customOptions: transcription.transcriptionModelOptionsSchema(),
    );
  }

  /// Builds the embedder [embedderName] against `POST /v1/embeddings`.
  ///
  /// Like [_createModel], this resolves any name: an embedder released after
  /// this version of the plugin, or one a compatible host serves under a name
  /// OpenAI never used, works as soon as it is named.
  Embedder _createEmbedder(String embedderName) {
    return Embedder(
      name: '$_pluginName/$embedderName',
      customOptions: embed.embedderOptionsSchema(),
      metadata: {
        'model': {..._embedderInfoFor(embedderName)},
      },
      fn: (req, ctx) async {
        if (req.input.isEmpty) {
          // Nothing to embed, and an empty `input` is a 400. Answering
          // directly keeps `embed(documents: [])` from costing a request.
          return EmbedResponse(embeddings: []);
        }

        final options = embed.parseEmbedderOptions(req.options);
        if (_ownHost) {
          // Only OpenAI's own host is held to the catalog. Advertising a
          // vector length that turns out wrong costs a bad number in the Dev
          // UI; refusing a request the backend would have served costs the
          // caller the feature outright, so the claim is worth less confidence
          // when it is load-bearing than when it is advisory.
          embed.validateEmbedderDimensions(embedderName, options.dimensions);
        }
        final inputs = embed.embeddingInputs(req.input);

        final resolvedConfig = await _resolveClientConfig();
        final rewrite = provider.rewriteEmbeddingBody;
        final transport = rewrite == null
            ? httpClient
            : ChatBodyClient(
                httpClient ?? http.Client(),
                rewriteRequest: rewrite,
                endpoint: '/embeddings',
              );
        final client = sdk.OpenAIClient.withApiKey(
          resolvedConfig.apiKey,
          baseUrl: resolvedConfig.baseUrl,
          defaultHeaders: resolvedConfig.headers,
          httpClient: transport,
        );

        try {
          // Batches go out one at a time rather than in parallel: a corpus
          // large enough to need splitting is also large enough for a fan-out
          // to trip the account's rate limit.
          final embeddings = <Embedding>[];
          for (final batch in embed.embeddingBatches(inputs)) {
            final response = await client.embeddings.create(
              sdk.EmbeddingRequest(
                model: embedderName,
                input: sdk.EmbeddingInput.textList(batch),
                dimensions: options.dimensions,
                user: options.user,
              ),
            );
            embeddings.addAll(
              embed.toGenkitEmbeddings(response, expectedCount: batch.length),
            );
          }
          return EmbedResponse(embeddings: embeddings);
        } catch (e, stackTrace) {
          Error.throwWithStackTrace(
            _toGenkitException(e, stackTrace),
            stackTrace,
          );
        } finally {
          if (httpClient == null) {
            client.close();
            transport?.close();
          }
        }
      },
    );
  }

  /// The options schema of a chat model: both transports' options when the
  /// provider serves the Responses API, else the Chat Completions ones.
  SchemanticType<Object> get _chatModelOptionsSchema =>
      provider.supportsResponses
      ? OpenAIModelOptions.$schema
      : chat.chatModelOptionsSchema();

  Model _createModel(String modelName, ModelInfo? info) {
    final modelInfo = info ?? _listedInfo[modelName] ?? _infoFor(modelName);

    return Model(
      name: '$_pluginName/$modelName',
      customOptions: _chatModelOptionsSchema,
      metadata: {'model': modelInfo.toJson()},
      fn: (modelRequest, ctx) async {
        final options = chat.parseChatModelOptions(modelRequest.config);
        // `version` overrides the resolved action's id, so it - not
        // [modelName] - is the model that will answer, and the model the
        // catalog has to be asked about.
        final wireModel = options.version ?? modelName;
        final api = resolveTransport(
          requestValue: modelRequest.config?['transport'],
          pluginDefault: _defaultTransport,
          wireModel: wireModel,
          curatedDefault: _responsesHost,
        );
        if (api == OpenAITransport.responses) {
          if (!provider.supportsResponses) throw _noResponsesApi();
          return _generateResponses(modelName, modelRequest, ctx);
        }
        if (provider.supportsResponses) {
          _refuseResponsesOnlyKeys(modelRequest.config);
          _refuseChatTools(wireModel, modelRequest);
          _warnResponsesKeys(modelRequest.config);
        }
        // Levels first, model second. `gpt-4o` with `'extreme'` has two
        // things wrong with it, and the level is the one the caller can fix
        // without knowing the catalog - so it is the one to name. Which levels
        // a host has is left to the host: DeepSeek maps the ones it lacks onto
        // its own rather than refusing them.
        final reasoningEffort = chat.toReasoningEffort(options.reasoningEffort);
        final verbosity = chat.toVerbosity(options.verbosity);
        if (_ownHost) {
          _requireReasoningModel(wireModel, options.reasoningEffort);
        }
        // A dialect rule, not a catalog one, so it holds on any host - as the
        // body rewrite does.
        if (!provider.acceptsFileParts) {
          _refuseFileParts(modelRequest.messages);
        }

        final resolvedConfig = await _resolveClientConfig();
        final transport = _chatTransport();
        final client = sdk.OpenAIClient.withApiKey(
          resolvedConfig.apiKey,
          baseUrl: resolvedConfig.baseUrl,
          defaultHeaders: resolvedConfig.headers,
          httpClient: transport,
        );

        try {
          final tools = modelRequest.tools
              ?.map(GenkitConverter.toOpenAITool)
              .toList();

          final messages = GenkitConverter.toOpenAIMessages(
            modelRequest.messages,
            options.visualDetailLevel,
            // Only with tools: that is the case DeepSeek documents as losing
            // context, and the rest of the time the field is ignored.
            replayReasoning:
                provider.replaysReasoning && tools != null && tools.isNotEmpty,
            replayReasoningSource: provider.reasoningSource,
          );

          // A host that cannot be handed a schema needs the prompt to carry
          // it, and DeepSeek additionally refuses a JSON request whose prompt
          // never says "json". Appended last so it is the most recent thing
          // the model read.
          if (!provider.supportsJsonSchema &&
              chat.isJsonStructuredOutput(
                modelRequest.output?.format,
                modelRequest.output?.contentType,
              )) {
            final instruction = chat.jsonObjectInstruction(
              modelRequest.messages,
              modelRequest.output?.schema,
            );
            if (instruction != null) {
              messages.add(sdk.ChatMessage.system(instruction));
            }
          }

          final unwrapRoot = chat.needsRootWrapper(
            format: modelRequest.output?.format,
            contentType: modelRequest.output?.contentType,
            schema: modelRequest.output?.schema,
            supportsJsonSchema: provider.supportsJsonSchema,
            objectSchemaRoot: provider.objectSchemaRoot,
          );
          final request = sdk.ChatCompletionCreateRequest(
            model: wireModel,
            messages: messages,
            // Some OpenAI-compatible providers reject an empty tools array.
            tools: (tools == null || tools.isEmpty) ? null : tools,
            // `tool_choice` without tools is rejected, so it rides with them.
            toolChoice: (tools == null || tools.isEmpty)
                ? null
                : _toOpenAIToolChoice(modelRequest.toolChoice),
            temperature: options.temperature,
            topP: options.topP,
            // OpenAI deprecated `max_tokens` for `max_completion_tokens`;
            // most compatible hosts never followed, and one that reads only
            // the older name ignores the newer one silently rather than
            // refusing it, so the limit has to go out under the name the host
            // actually reads.
            maxTokens: provider.usesLegacyMaxTokens ? options.maxTokens : null,
            maxCompletionTokens: provider.usesLegacyMaxTokens
                ? null
                : options.maxTokens,
            stop: options.stop,
            presencePenalty: options.presencePenalty,
            frequencyPenalty: options.frequencyPenalty,
            seed: options.seed,
            user: options.user,
            responseFormat: chat.buildOpenAIResponseFormat(
              format: modelRequest.output?.format,
              contentType: modelRequest.output?.contentType,
              schema: modelRequest.output?.schema,
              jsonMode: options.jsonMode,
              supportsJsonSchema: provider.supportsJsonSchema,
              wrapRoot: unwrapRoot,
            ),
            reasoningEffort: reasoningEffort,
            verbosity: verbosity,
          );
          if (ctx.streamingRequested) {
            return await _handleStreaming(client, request, ctx, unwrapRoot);
          } else {
            return await _handleNonStreaming(client, request, unwrapRoot);
          }
        } catch (e, stackTrace) {
          Error.throwWithStackTrace(
            _toGenkitException(e, stackTrace),
            stackTrace,
          );
        } finally {
          if (httpClient == null) {
            // The SDK closes only a client it built itself, so a transport we
            // supplied is ours to close - and closing it closes the socket
            // client underneath.
            client.close();
            transport?.close();
          }
        }
      },
    );
  }

  GenkitException _noResponsesApi() => GenkitException(
    '$_pluginName does not support the Responses API.',
    status: StatusCode.invalidArgument,
  );

  /// Rejects config keys only the Responses transport takes, rather than
  /// dropping them from a Chat Completions request.
  void _refuseResponsesOnlyKeys(Map<String, dynamic>? config) {
    final keys = [
      for (final key in responsesOnlyConfigKeys)
        if (switch (config?[key]) {
          null => false,
          '' when key == 'previousResponseId' => false,
          List(isEmpty: true) when key == 'tools' => false,
          _ => true,
        })
          key,
    ];
    if (keys.isEmpty) return;
    throw GenkitException(
      '${keys.join(', ')} ${keys.length == 1 ? 'needs' : 'need'} the '
      'responses transport; this request uses chat_completions.',
      status: StatusCode.invalidArgument,
    );
  }

  /// Rejects Genkit tools for a curated model that takes them only on the
  /// Responses API, naming the way to get them.
  void _refuseChatTools(String wireModel, ModelRequest request) {
    if (!_responsesHost || (request.tools?.isEmpty ?? true)) return;
    if (customModels.any((m) => m.name == wireModel)) return;
    if (!chatToolsUnsupportedModels.contains(wireModel.toLowerCase())) return;
    throw GenkitException(
      '$wireModel does not take tools on the chat_completions transport. Use '
      "openAI.responsesModel('$wireModel') or set transport: 'responses'.",
      status: StatusCode.invalidArgument,
    );
  }

  /// Warns about config keys that a Chat Completions request does not send.
  void _warnResponsesKeys(Map<String, dynamic>? config) {
    final keys = [
      for (final key in responsesTransportConfigKeys)
        if (config?[key] != null) key,
    ];
    if (keys.isEmpty) return;
    _logger.warning(
      'Ignoring ${keys.join(', ')}: only the responses transport uses '
      '${keys.length == 1 ? 'it' : 'them'}, and this request uses '
      'chat_completions.',
    );
  }

  /// Serves a chat model request through `POST /responses`.
  Future<ModelResponse> _generateResponses(
    String modelName,
    ModelRequest modelRequest,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx,
  ) async {
    final options = parseResponsesOptions(modelRequest.config);
    final wireModel = options.version ?? modelName;
    if (_ownHost) {
      _requireReasoningModel(wireModel, options.reasoningEffort);
    }

    final resolvedConfig = await _resolveClientConfig();
    final timeout = options.timeout;
    final client = ResponsesClient(
      apiKey: resolvedConfig.apiKey,
      baseUrl: resolvedConfig.baseUrl,
      headers: resolvedConfig.headers,
      httpClient: httpClient,
      timeout: timeout == null
          ? ResponsesClient.defaultTimeout
          : Duration(milliseconds: timeout),
    );
    try {
      return await runResponses(
        client: client,
        request: modelRequest,
        options: options,
        wireModel: wireModel,
        objectSchemaRoot: provider.objectSchemaRoot,
        ownHost: _responsesHost,
        ctx: ctx,
      );
    } catch (e, stackTrace) {
      Error.throwWithStackTrace(_toGenkitException(e, stackTrace), stackTrace);
    } finally {
      if (httpClient == null) client.close();
    }
  }

  /// The transport for a chat-completions call.
  ///
  /// Plain [httpClient] unless the provider needs to rewrite the encoded body,
  /// in which case the client is wrapped - building the socket client here
  /// when the caller supplied none, since the SDK will no longer build one of
  /// its own.
  http.Client? _chatTransport() {
    final rewriteRequest = provider.rewriteChatBody;
    final rewriteReply = provider.rewriteChatReply;
    if (rewriteRequest == null && rewriteReply == null) return httpClient;
    return ChatBodyClient(
      httpClient ?? http.Client(),
      rewriteRequest: rewriteRequest,
      rewriteReply: rewriteReply,
    );
  }

  /// Maps a failure from the OpenAI SDK onto a [GenkitException], preserving
  /// the HTTP status when there was one.
  ///
  /// Returned rather than thrown, and rethrown by the call sites through
  /// `Error.throwWithStackTrace`: a plain `throw` restamps the trace at the
  /// throw site, which for an exception that was already a [GenkitException]
  /// would lose the origin `rethrow` used to keep.
  GenkitException _toGenkitException(Object e, StackTrace stackTrace) {
    if (e is GenkitException) return e;

    StatusCode? status;
    String? details;

    if (e is sdk.ApiException) {
      status = StatusCode.fromHttpStatus(e.statusCode);
      details = e.body?.toString();
    }

    return GenkitException(
      'OpenAI API error: $e',
      status: status,
      details: details ?? e.toString(),
      cause: e,
      stackTrace: stackTrace,
    );
  }

  /// Rejects a `reasoningEffort` aimed at a curated model that does not
  /// accept it, or at a level the model does not take where the provider
  /// lists them (see [OpenAIProvider.reasoningEffortsFor]).
  ///
  /// OpenAI's 400 names the parameter but not the model. Uncurated and
  /// caller-declared models are left to the API.
  void _requireReasoningModel(String modelName, String? reasoningEffort) {
    if (reasoningEffort == null) return;
    // A caller who registered the model said more about it than the catalog
    // can: `models:` is how a name is corrected or extended, so a declared
    // model is left to the API to judge, as an uncurated one is.
    if (customModels.any((m) => m.name == modelName)) return;
    final reasons = provider.reasonsFor(modelName);
    if (reasons == false) {
      throw GenkitException(
        // The name that will be on the wire, not the curated alias it
        // resolved through: a `version` of `gpt-4o-2024-11-20` is what the
        // caller set and what the host will answer for.
        '$modelName does not accept reasoningEffort.',
        status: StatusCode.invalidArgument,
      );
    }
    final levels = provider.reasoningEffortsFor?.call(modelName);
    if (reasons == true &&
        levels != null &&
        !levels.contains(reasoningEffort)) {
      throw GenkitException(
        '$modelName accepts a reasoningEffort of ${levels.join(', ')}, not '
        '"$reasoningEffort".',
        status: StatusCode.invalidArgument,
      );
    }
  }

  /// Rejects non-image media for a host that takes no OpenAI `file` part,
  /// rather than sending a request it will reject as a whole.
  ///
  /// Inline data is refused because it would go out as a `file` part. A URL
  /// whose declared type is not an image is refused too: it would go out as
  /// `image_url`, and the host would fail it as an image it cannot read.
  ///
  /// Only user turns are checked: they are the only ones whose media is sent.
  void _refuseFileParts(List<Message> messages) {
    for (final message in messages) {
      if (message.role != Role.user) continue;
      for (final part in message.content) {
        final media = part.media;
        if (media == null) continue;
        final mimeType = GenkitConverter.mimeTypeOf(media);
        if (GenkitConverter.sendsAsFilePart(part)) {
          throw GenkitException(
            '$_pluginName does not accept inline $mimeType media. Only images '
            'can be sent inline.',
            status: StatusCode.invalidArgument,
          );
        }
        if (!media.url.startsWith('data:') &&
            !mimeType.toLowerCase().startsWith('image/')) {
          throw GenkitException(
            '$_pluginName does not accept $mimeType media by URL. Only images '
            'can be sent.',
            status: StatusCode.invalidArgument,
          );
        }
      }
    }
  }

  /// Handle streaming response
  Future<ModelResponse> _handleStreaming(
    sdk.OpenAIClient client,
    sdk.ChatCompletionCreateRequest request,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx,
    bool unwrapRoot,
  ) async {
    final unwrapper = unwrapRoot ? WrapperStreamUnwrapper() : null;
    void sendText(String text) {
      if (text.isEmpty) return;
      ctx.sendChunk(
        ModelResponseChunk(index: 0, content: [TextPart(text: text)]),
      );
    }

    final streamRequest = request.copyWith(
      streamOptions: const sdk.StreamOptions(includeUsage: true),
    );
    final stream = client.chat.completions.createStream(streamRequest);
    final accumulator = sdk.ChatStreamAccumulator();

    try {
      await for (final chunk in stream) {
        accumulator.add(chunk);

        // Reasoning streams ahead of the answer, so it is forwarded as it
        // arrives rather than held back until the final message - watching a
        // reasoning model think is most of why its stream is worth reading.
        final delta = chunk.choices?.firstOrNull?.delta;
        final reasoning = GenkitConverter.reasoningParts(
          reasoningContent: delta?.reasoningContent,
          reasoning: delta?.reasoning,
          reasoningDetails: delta?.reasoningDetails,
          reasoningSource: provider.reasoningSource,
        );
        if (reasoning.isNotEmpty) {
          ctx.sendChunk(ModelResponseChunk(index: 0, content: reasoning));
        }

        // Text before a tool call is a preamble, not the output, so it is
        // sent as it streamed.
        if (unwrapper != null && (delta?.toolCalls?.isNotEmpty ?? false)) {
          sendText(unwrapper.passThrough());
        }

        final textDelta = chunk.textDelta;
        if (textDelta != null) {
          if (unwrapper != null) {
            sendText(unwrapper.push(textDelta));
          } else {
            ctx.sendChunk(
              ModelResponseChunk(
                index: 0,
                content: [TextPart(text: textDelta)],
              ),
            );
          }
        }
      }
      if (unwrapper != null) sendText(unwrapper.flush());
    } catch (e, stackTrace) {
      if (e is GenkitException) rethrow;
      throw GenkitException(
        'Error in streaming: $e',
        cause: e,
        stackTrace: stackTrace,
      );
    }

    final response = accumulator.toChatCompletion();
    final choice = response.choices.first;
    var message = GenkitConverter.fromOpenAIAssistantMessage(
      choice.message,
      reasoningSource: provider.reasoningSource,
      streamed: true,
    );
    if (unwrapRoot) message = unwrapMessage(message);

    return ModelResponse(
      finishReason: GenkitConverter.mapFinishReason(choice.finishReason?.value),
      message: message,
      usage: GenkitConverter.mapUsage(response.usage),
      raw: response.toJson(),
    );
  }

  /// Handle non-streaming response
  Future<ModelResponse> _handleNonStreaming(
    sdk.OpenAIClient client,
    sdk.ChatCompletionCreateRequest request,
    bool unwrapRoot,
  ) async {
    final response = await client.chat.completions.create(request);

    if (response.choices.isEmpty) {
      throw GenkitException('Model returned no choices.');
    }

    final choice = response.choices.first;
    var message = GenkitConverter.fromOpenAIAssistantMessage(
      choice.message,
      reasoningSource: provider.reasoningSource,
    );
    if (unwrapRoot) message = unwrapMessage(message);

    return ModelResponse(
      finishReason: GenkitConverter.mapFinishReason(choice.finishReason?.value),
      message: message,
      usage: GenkitConverter.mapUsage(response.usage),
      raw: response.toJson(),
    );
  }

  /// Builds a text-to-speech model action.
  ///
  /// Speech models take the prompt text and return a single audio
  /// [MediaPart] holding a base64 data URL. Streaming is not supported by the
  /// `/audio/speech` endpoint, so streaming requests are ignored.
  Model _createSpeechModel(String modelName, ModelInfo? info) {
    final modelInfo =
        info ?? speech.speechModelInfo(modelName, compat: !_ownHost);

    return Model(
      name: '$_pluginName/$modelName',
      customOptions: speech.speechModelOptionsSchema(),
      metadata: {'model': modelInfo.toJson()},
      fn: (modelRequest, ctx) async {
        final options = speech.parseSpeechModelOptions(modelRequest.config);
        speech.validateSpeechOptions(options);
        final input = _speechInputText(modelRequest);

        final resolvedConfig = await _resolveClientConfig();
        final client = sdk.OpenAIClient.withApiKey(
          resolvedConfig.apiKey,
          baseUrl: resolvedConfig.baseUrl,
          defaultHeaders: resolvedConfig.headers,
          httpClient: httpClient,
        );

        try {
          final format =
              options.responseFormat ?? speech.defaultSpeechResponseFormat;
          final resolvedModel = options.version ?? modelName;

          final body = sdk.SpeechRequest(
            model: resolvedModel,
            input: input,
            voice: sdk.AudioVoice.named(
              options.voice ?? speech.defaultSpeechVoice,
            ),
            instructions: options.instructions,
            responseFormat: options.responseFormat == null
                ? null
                : sdk.SpeechResponseFormat.fromJson(format),
            speed: options.speed,
          );

          final bytes = await client.audio.speech.create(body);
          if (bytes.isEmpty) {
            // Reported as success this would reach the caller as
            // `data:audio/mpeg;base64,` and be written out as an empty file,
            // which looks like a bug in their code rather than ours.
            throw GenkitException(
              'The speech endpoint returned no audio.',
              status: StatusCode.internal,
            );
          }
          final contentType =
              speech.speechResponseFormatMediaTypes[format] ?? 'audio/mpeg';

          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                MediaPart(
                  media: Media(
                    contentType: contentType,
                    url: 'data:$contentType;base64,${base64Encode(bytes)}',
                  ),
                ),
              ],
            ),
          );
        } catch (e, stackTrace) {
          if (e is GenkitException) {
            rethrow;
          }

          StatusCode? status;
          String? details;

          if (e is sdk.ApiException) {
            status = StatusCode.fromHttpStatus(e.statusCode);
            details = e.body?.toString();
          }

          throw GenkitException(
            'OpenAI API error: $e',
            status: status,
            details: details ?? e.toString(),
            cause: e,
            stackTrace: stackTrace,
          );
        } finally {
          if (httpClient == null) {
            client.close();
          }
        }
      },
    );
  }

  /// Extracts the text to synthesize: the first message only, matching the
  /// JS plugin's `toTTSRequest`.
  String _speechInputText(ModelRequest request) {
    if (request.messages.isEmpty) {
      throw GenkitException(
        'Speech models require a prompt, but no messages were provided.',
        status: StatusCode.invalidArgument,
      );
    }

    // The last non-system message, not the first message. Core appends
    // `system` ahead of `messages` and `prompt`, so `first` reads the system
    // instruction aloud and never sees the prompt at all; and in a multi-turn
    // conversation the newest turn is the one being spoken.
    final spoken = request.messages.lastWhere(
      (message) => message.role != Role.system,
      orElse: () => throw GenkitException(
        'Speech models require a prompt, but only a system message was '
        'provided.',
        status: StatusCode.invalidArgument,
      ),
    );

    final text = spoken.text;
    if (text.trim().isEmpty) {
      throw GenkitException(
        'Speech models require non-empty prompt text.',
        status: StatusCode.invalidArgument,
      );
    }

    return text;
  }

  /// Builds a speech-to-text model action.
  ///
  /// Transcription models read an audio [MediaPart] out of the request and
  /// return the transcript as a single text part. The request is a
  /// hand-built multipart upload rather than an SDK call: the SDK's
  /// `TranscriptionRequest` cannot express `chunking_strategy` or `include`,
  /// and its `create()` always JSON-decodes the response, which breaks the
  /// `text`, `srt` and `vtt` formats.
  Model _createTranscriptionModel(String modelName, ModelInfo? info) {
    final modelInfo =
        info ??
        transcription.transcriptionModelInfo(modelName, compat: !_ownHost);

    return Model(
      name: '$_pluginName/$modelName',
      customOptions: transcription.transcriptionModelOptionsSchema(),
      metadata: {'model': modelInfo.toJson()},
      fn: (modelRequest, ctx) async {
        final options = transcription.parseTranscriptionModelOptions(
          modelRequest.config,
        );

        if (modelRequest.output?.format == 'media') {
          throw GenkitException(
            'Transcription models return text; output format '
            "'media' is not supported.",
            status: StatusCode.invalidArgument,
          );
        }

        final audio = _transcriptionAudio(modelRequest);
        final resolvedModel = options.version ?? modelName;
        final format = _transcriptionResponseFormat(modelRequest, options);
        final translate =
            options.translate == true &&
            transcription.supportsTranslation(resolvedModel);

        final resolvedConfig = await _resolveClientConfig();
        final client = httpClient ?? http.Client();

        try {
          final endpoint = translate
              ? 'audio/translations'
              : 'audio/transcriptions';
          final url = _endpointUri(
            resolvedConfig.baseUrl ?? _defaultBaseUrl,
            endpoint,
          );

          final request = http.MultipartRequest('POST', url)
            ..headers['Authorization'] = 'Bearer ${resolvedConfig.apiKey}';
          resolvedConfig.headers?.forEach((key, value) {
            request.headers[key] = value;
          });

          request.files.add(
            http.MultipartFile.fromBytes(
              'file',
              audio.bytes,
              filename: transcription.audioFilenameFor(audio.mimeType),
            ),
          );
          request.fields['model'] = resolvedModel;
          request.fields['response_format'] = format;

          final prompt = options.prompt ?? modelRequest.messages.first.text;
          if (prompt.trim().isNotEmpty) {
            request.fields['prompt'] = prompt;
          }
          if (options.temperature != null) {
            request.fields['temperature'] = '${options.temperature}';
          }

          // The translations endpoint only accepts file, model, prompt,
          // response_format and temperature.
          if (!translate) {
            if (options.language != null) {
              request.fields['language'] = options.language!;
            }
            final chunking = options.chunkingStrategy;
            if (chunking != null) {
              request.fields['chunking_strategy'] = chunking is String
                  ? chunking
                  : jsonEncode(chunking);
            }
            for (final value in options.include ?? const <String>[]) {
              _addRepeatedField(request, 'include[]', value);
            }
            for (final value
                in options.timestampGranularities ?? const <String>[]) {
              _addRepeatedField(request, 'timestamp_granularities[]', value);
            }
          }

          final response = await http.Response.fromStream(
            await client.send(request),
          );

          if (response.statusCode < 200 || response.statusCode >= 300) {
            throw GenkitException(
              'OpenAI API error: HTTP ${response.statusCode}',
              status: StatusCode.fromHttpStatus(response.statusCode),
              details: response.body,
            );
          }

          final decoded = _decodedTranscript(response.body, format);
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                TextPart(
                  text: _transcriptText(
                    response.body,
                    format,
                    decoded,
                    wantsJson: modelRequest.output?.format == 'json',
                  ),
                ),
              ],
            ),
            // Timestamps, segments and logprobs only exist here. The text
            // part carries the transcript; `raw` is where a caller reaches for
            // everything `verbose_json` and `include` were asked for. `text`,
            // `srt` and `vtt` have nothing beyond the transcript, and `raw`
            // takes an object, so they leave it unset.
            raw: decoded is Map<String, dynamic> ? decoded : null,
          );
        } catch (e, stackTrace) {
          if (e is GenkitException) {
            rethrow;
          }

          throw GenkitException(
            'OpenAI API error: $e',
            details: e.toString(),
            cause: e,
            stackTrace: stackTrace,
          );
        } finally {
          if (httpClient == null) {
            client.close();
          }
        }
      },
    );
  }

  /// Adds a repeated multipart field.
  ///
  /// `MultipartRequest.fields` is a plain map and cannot hold duplicate keys,
  /// but OpenAI expects array parameters as repeated fields.
  void _addRepeatedField(
    http.MultipartRequest request,
    String name,
    String value,
  ) {
    request.files.add(http.MultipartFile.fromString(name, value));
  }

  /// Extracts the audio to transcribe from the first message.
  ({Uint8List bytes, String mimeType}) _transcriptionAudio(
    ModelRequest request,
  ) {
    final media = request.messages.isEmpty
        ? null
        : request.messages.first.media;
    if (media == null) {
      throw GenkitException(
        'Transcription models require an audio media part in the request.',
        status: StatusCode.invalidArgument,
      );
    }

    final uri = Uri.tryParse(media.url);
    final data = uri?.data;
    if (data == null) {
      throw GenkitException(
        'Transcription models require audio as a base64 data URL; '
        'got ${media.url.split(':').first}.',
        status: StatusCode.invalidArgument,
      );
    }

    final mimeType = (media.contentType ?? data.mimeType)
        .split(';')
        .first
        .trim();
    return (bytes: data.contentAsBytes(), mimeType: mimeType);
  }

  /// Resolves the transcript format, rejecting combinations OpenAI cannot
  /// satisfy.
  String _transcriptionResponseFormat(
    ModelRequest request,
    transcription.OpenAITranscriptionOptions options,
  ) {
    final requested = options.responseFormat;
    final wantsJson = request.output?.format == 'json';

    if (wantsJson &&
        requested != null &&
        requested != 'json' &&
        requested != 'verbose_json') {
      throw GenkitException(
        "Response format '$requested' cannot satisfy output format 'json'.",
        status: StatusCode.invalidArgument,
      );
    }

    if (requested != null) {
      return requested;
    }
    return wantsJson
        ? 'json'
        : transcription.defaultTranscriptionResponseFormat;
  }

  /// The transcript response decoded, or null when it is not JSON.
  ///
  /// `text`, `srt` and `vtt` are transcripts, not documents; a `json` or
  /// `verbose_json` body that will not parse is left to the caller to see
  /// verbatim rather than failing the request.
  Object? _decodedTranscript(String body, String format) {
    if (format != 'json' && format != 'verbose_json') return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  /// The text a transcription answers with.
  ///
  /// The transcript itself by default: a caller asking a transcription model
  /// for audio wants the words, not `{"text": "the words"}`. When the request
  /// asked for `json` output, the object goes through whole instead, so that
  /// Genkit's own parsing has something to parse and `response.output` is not
  /// silently null. Everything either way is also on [ModelResponse.raw].
  String _transcriptText(
    String body,
    String format,
    Object? decoded, {
    required bool wantsJson,
  }) {
    if (decoded == null) return body;
    if (wantsJson) return body;
    if (decoded is Map && decoded['text'] is String) {
      return decoded['text'] as String;
    }
    return body;
  }

  /// The URI of [endpoint] under [baseUrl].
  ///
  /// Built by extending the base URL's path segments rather than by joining
  /// strings: a base URL carrying a query (`/v1?api-version=...`, as Azure's
  /// does) would otherwise end up with the endpoint path inside the query
  /// value, and a trailing slash would produce a doubled separator some hosts
  /// reject.
  Uri _endpointUri(String baseUrl, String endpoint) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        ...endpoint.split('/'),
      ],
    );
  }
}

/// Host the SDK dials when no base URL is given.
const _openAIHost = 'api.openai.com';

final class _ResolvedClientConfig {
  final String apiKey;
  final String? baseUrl;
  final Map<String, String>? headers;

  const _ResolvedClientConfig({
    required this.apiKey,
    required this.baseUrl,
    required this.headers,
  });
}

/// Maps the portable Genkit tool choice onto OpenAI's `tool_choice`. The
/// values line up one to one; unknown values are left unset rather than
/// guessed at.
sdk.ToolChoice? _toOpenAIToolChoice(ToolChoice? choice) =>
    switch (choice?.value) {
      'auto' => const sdk.ToolChoiceAuto(),
      'required' => const sdk.ToolChoiceRequired(),
      'none' => const sdk.ToolChoiceNone(),
      _ => null,
    };

/// Keeps the raw entries of a `GET /models` reply as it passes through to the
/// SDK, keyed by id.
class _ListingCapture extends http.BaseClient {
  _ListingCapture(this._inner);

  final http.Client _inner;

  /// The entries of the last listing read, by id.
  final listings = <String, Map<String, dynamic>>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (request.method != 'GET' ||
        !request.url.path.endsWith('/models') ||
        response.statusCode < 200 ||
        response.statusCode >= 300) {
      return response;
    }
    final bytes = await response.stream.toBytes();
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      final data = decoded is Map ? decoded['data'] : null;
      if (data is List) {
        for (final entry in data.whereType<Map>()) {
          final id = entry['id'];
          if (id is String) listings[id] = entry.cast<String, dynamic>();
        }
      }
    } on FormatException {
      // The SDK reports a body it cannot read; that is not ours to do.
    }
    return http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
