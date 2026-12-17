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

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format width=80

part of 'responses_options.dart';

// **************************************************************************
// SchemaGenerator
// **************************************************************************

/// Options for an OpenAI chat model that either transport can serve.
///
/// The options of both transports in one schema. `stop`, `presencePenalty`,
/// `frequencyPenalty` and `seed` are Chat Completions settings and a Responses
/// request does not send them. `store`, `strict` and `timeout` are Responses
/// settings and a Chat Completions request does not send them. A Chat
/// Completions request refuses `previousResponseId`, `reasoningSummary` and a
/// non-empty `tools` config key with INVALID_ARGUMENT.
base class OpenAIModelOptions {
  /// Creates a [OpenAIModelOptions] from a JSON map.
  factory OpenAIModelOptions.fromJson(Map<String, dynamic> json) =>
      $schema.parse(json);

  OpenAIModelOptions._(this._json);

  OpenAIModelOptions({
    String? version,
    double? temperature,
    double? topP,
    int? maxTokens,
    List<String>? stop,
    double? presencePenalty,
    double? frequencyPenalty,
    int? seed,
    String? user,
    bool? jsonMode,
    String? visualDetailLevel,
    String? reasoningEffort,
    String? verbosity,
    String? transport,
    bool? store,
    String? previousResponseId,
    String? reasoningSummary,
    bool? strict,
    List<Map<String, dynamic>>? tools,
    int? timeout,
  }) {
    _json = {
      'version': ?version,
      'temperature': ?temperature,
      'topP': ?topP,
      'maxTokens': ?maxTokens,
      'stop': ?stop,
      'presencePenalty': ?presencePenalty,
      'frequencyPenalty': ?frequencyPenalty,
      'seed': ?seed,
      'user': ?user,
      'jsonMode': ?jsonMode,
      'visualDetailLevel': ?visualDetailLevel,
      'reasoningEffort': ?reasoningEffort,
      'verbosity': ?verbosity,
      'transport': ?transport,
      'store': ?store,
      'previousResponseId': ?previousResponseId,
      'reasoningSummary': ?reasoningSummary,
      'strict': ?strict,
      'tools': ?tools,
      'timeout': ?timeout,
    };
  }

  late final Map<String, dynamic> _json;

  /// The JSON schema and type descriptor for [OpenAIModelOptions].
  static const SchemanticType<OpenAIModelOptions> $schema =
      _OpenAIModelOptionsTypeFactory();

  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  String? get version {
    return _json['version'] as String?;
  }

  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  set version(String? value) {
    if (value == null) {
      _json.remove('version');
    } else {
      _json['version'] = value;
    }
  }

  /// Sampling temperature (0.0 - 2.0)
  double? get temperature {
    return (_json['temperature'] as num?)?.toDouble();
  }

  /// Sampling temperature (0.0 - 2.0)
  set temperature(double? value) {
    if (value == null) {
      _json.remove('temperature');
    } else {
      _json['temperature'] = value;
    }
  }

  /// Nucleus sampling (0.0 - 1.0)
  double? get topP {
    return (_json['topP'] as num?)?.toDouble();
  }

  /// Nucleus sampling (0.0 - 1.0)
  set topP(double? value) {
    if (value == null) {
      _json.remove('topP');
    } else {
      _json['topP'] = value;
    }
  }

  /// Maximum tokens to generate
  int? get maxTokens {
    return (_json['maxTokens'] as num?)?.toInt();
  }

  /// Maximum tokens to generate
  set maxTokens(int? value) {
    if (value == null) {
      _json.remove('maxTokens');
    } else {
      _json['maxTokens'] = value;
    }
  }

  /// Stop sequences. Chat Completions only.
  List<String>? get stop {
    return (_json['stop'] as List?)?.cast<String>();
  }

  /// Stop sequences. Chat Completions only.
  set stop(List<String>? value) {
    if (value == null) {
      _json.remove('stop');
    } else {
      _json['stop'] = value;
    }
  }

  /// Presence penalty (-2.0 - 2.0). Chat Completions only.
  double? get presencePenalty {
    return (_json['presencePenalty'] as num?)?.toDouble();
  }

  /// Presence penalty (-2.0 - 2.0). Chat Completions only.
  set presencePenalty(double? value) {
    if (value == null) {
      _json.remove('presencePenalty');
    } else {
      _json['presencePenalty'] = value;
    }
  }

  /// Frequency penalty (-2.0 - 2.0). Chat Completions only.
  double? get frequencyPenalty {
    return (_json['frequencyPenalty'] as num?)?.toDouble();
  }

  /// Frequency penalty (-2.0 - 2.0). Chat Completions only.
  set frequencyPenalty(double? value) {
    if (value == null) {
      _json.remove('frequencyPenalty');
    } else {
      _json['frequencyPenalty'] = value;
    }
  }

  /// Seed for deterministic sampling. Chat Completions only.
  int? get seed {
    return (_json['seed'] as num?)?.toInt();
  }

  /// Seed for deterministic sampling. Chat Completions only.
  set seed(int? value) {
    if (value == null) {
      _json.remove('seed');
    } else {
      _json['seed'] = value;
    }
  }

  /// User identifier for abuse detection
  String? get user {
    return _json['user'] as String?;
  }

  /// User identifier for abuse detection
  set user(String? value) {
    if (value == null) {
      _json.remove('user');
    } else {
      _json['user'] = value;
    }
  }

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  bool? get jsonMode {
    return _json['jsonMode'] as bool?;
  }

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  set jsonMode(bool? value) {
    if (value == null) {
      _json.remove('jsonMode');
    } else {
      _json['jsonMode'] = value;
    }
  }

  /// Visual detail level for images ('auto', 'low', 'high')
  String? get visualDetailLevel {
    return _json['visualDetailLevel'] as String?;
  }

  /// Visual detail level for images ('auto', 'low', 'high')
  set visualDetailLevel(String? value) {
    if (value == null) {
      _json.remove('visualDetailLevel');
    } else {
      _json['visualDetailLevel'] = value;
    }
  }

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  String? get reasoningEffort {
    return _json['reasoningEffort'] as String?;
  }

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  set reasoningEffort(String? value) {
    if (value == null) {
      _json.remove('reasoningEffort');
    } else {
      _json['reasoningEffort'] = value;
    }
  }

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  String? get verbosity {
    return _json['verbosity'] as String?;
  }

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  set verbosity(String? value) {
    if (value == null) {
      _json.remove('verbosity');
    } else {
      _json['verbosity'] = value;
    }
  }

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// Unset, the plugin's `transport` option decides, then the model: on
  /// OpenAI's own host a model only the Responses API serves defaults to
  /// `responses`.
  String? get transport {
    return _json['transport'] as String?;
  }

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// Unset, the plugin's `transport` option decides, then the model: on
  /// OpenAI's own host a model only the Responses API serves defaults to
  /// `responses`.
  set transport(String? value) {
    if (value == null) {
      _json.remove('transport');
    } else {
      _json['transport'] = value;
    }
  }

  /// Whether OpenAI keeps the response. Responses transport only.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  bool? get store {
    return _json['store'] as bool?;
  }

  /// Whether OpenAI keeps the response. Responses transport only.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  set store(bool? value) {
    if (value == null) {
      _json.remove('store');
    } else {
      _json['store'] = value;
    }
  }

  /// Continues from a response OpenAI stored. Responses transport only.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  String? get previousResponseId {
    return _json['previousResponseId'] as String?;
  }

  /// Continues from a response OpenAI stored. Responses transport only.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  set previousResponseId(String? value) {
    if (value == null) {
      _json.remove('previousResponseId');
    } else {
      _json['previousResponseId'] = value;
    }
  }

  /// Asks a reasoning model for a summary of its reasoning. Responses
  /// transport only.
  String? get reasoningSummary {
    return _json['reasoningSummary'] as String?;
  }

  /// Asks a reasoning model for a summary of its reasoning. Responses
  /// transport only.
  set reasoningSummary(String? value) {
    if (value == null) {
      _json.remove('reasoningSummary');
    } else {
      _json['reasoningSummary'] = value;
    }
  }

  /// Whether the reply must match the output schema exactly. Responses
  /// transport only.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  bool? get strict {
    return _json['strict'] as bool?;
  }

  /// Whether the reply must match the output schema exactly. Responses
  /// transport only.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  set strict(bool? value) {
    if (value == null) {
      _json.remove('strict');
    } else {
      _json['strict'] = value;
    }
  }

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`. Responses
  /// transport only.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  List<Map<String, dynamic>>? get tools {
    return (_json['tools'] as List?)?.cast<Map<String, dynamic>>();
  }

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`. Responses
  /// transport only.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  set tools(List<Map<String, dynamic>>? value) {
    if (value == null) {
      _json.remove('tools');
    } else {
      _json['tools'] = value;
    }
  }

  /// Request timeout in milliseconds. Responses transport only.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  int? get timeout {
    return (_json['timeout'] as num?)?.toInt();
  }

  /// Request timeout in milliseconds. Responses transport only.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  set timeout(int? value) {
    if (value == null) {
      _json.remove('timeout');
    } else {
      _json['timeout'] = value;
    }
  }

  @override
  String toString() {
    return _json.toString();
  }

  /// Serializes this [OpenAIModelOptions] to a JSON map.
  Map<String, dynamic> toJson() {
    return _json;
  }
}

base class _OpenAIModelOptionsTypeFactory
    extends SchemanticType<OpenAIModelOptions> {
  const _OpenAIModelOptionsTypeFactory();

  @override
  OpenAIModelOptions parse(Object? json) {
    return OpenAIModelOptions._(json as Map<String, dynamic>);
  }

  @override
  JsonSchemaMetadata get schemaMetadata => JsonSchemaMetadata(
    name: 'OpenAIModelOptions',
    definition: <String, Object?>{
      'type': 'object',
      'properties': <String, Object?>{
        'version': <String, Object?>{'type': 'string'},
        'temperature': <String, Object?>{
          'type': 'number',
          'minimum': 0.0,
          'maximum': 2.0,
        },
        'topP': <String, Object?>{
          'type': 'number',
          'minimum': 0.0,
          'maximum': 1.0,
        },
        'maxTokens': <String, Object?>{'type': 'integer'},
        'stop': <String, Object?>{
          'type': 'array',
          'items': <String, Object?>{'type': 'string'},
        },
        'presencePenalty': <String, Object?>{
          'type': 'number',
          'minimum': -2.0,
          'maximum': 2.0,
        },
        'frequencyPenalty': <String, Object?>{
          'type': 'number',
          'minimum': -2.0,
          'maximum': 2.0,
        },
        'seed': <String, Object?>{'type': 'integer'},
        'user': <String, Object?>{'type': 'string'},
        'jsonMode': <String, Object?>{'type': 'boolean'},
        'visualDetailLevel': <String, Object?>{
          'type': 'string',
          'enum': ['auto', 'low', 'high'],
        },
        'reasoningEffort': <String, Object?>{
          'type': 'string',
          'enum': ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
        },
        'verbosity': <String, Object?>{
          'type': 'string',
          'enum': ['low', 'medium', 'high'],
        },
        'transport': <String, Object?>{
          'type': 'string',
          'enum': ['chat_completions', 'responses'],
        },
        'store': <String, Object?>{'type': 'boolean'},
        'previousResponseId': <String, Object?>{'type': 'string'},
        'reasoningSummary': <String, Object?>{
          'type': 'string',
          'enum': ['auto', 'concise', 'detailed'],
        },
        'strict': <String, Object?>{'type': 'boolean'},
        'tools': <String, Object?>{
          'type': 'array',
          'items': <String, Object?>{
            'type': 'object',
            'additionalProperties': <String, Object?>{},
          },
        },
        'timeout': <String, Object?>{'type': 'integer'},
      },
    },
    dependencies: [],
  );
}

/// The fields of [OpenAIResponsesOptions].
base class OpenAIResponsesFields {
  /// Creates a [OpenAIResponsesFields] from a JSON map.
  factory OpenAIResponsesFields.fromJson(Map<String, dynamic> json) =>
      $schema.parse(json);

  OpenAIResponsesFields._(this._json);

  OpenAIResponsesFields({
    String? version,
    double? temperature,
    double? topP,
    int? maxTokens,
    String? user,
    bool? jsonMode,
    String? visualDetailLevel,
    String? reasoningEffort,
    String? verbosity,
    String? transport,
    bool? store,
    String? previousResponseId,
    String? reasoningSummary,
    bool? strict,
    List<Map<String, dynamic>>? tools,
    int? timeout,
  }) {
    _json = {
      'version': ?version,
      'temperature': ?temperature,
      'topP': ?topP,
      'maxTokens': ?maxTokens,
      'user': ?user,
      'jsonMode': ?jsonMode,
      'visualDetailLevel': ?visualDetailLevel,
      'reasoningEffort': ?reasoningEffort,
      'verbosity': ?verbosity,
      'transport': ?transport,
      'store': ?store,
      'previousResponseId': ?previousResponseId,
      'reasoningSummary': ?reasoningSummary,
      'strict': ?strict,
      'tools': ?tools,
      'timeout': ?timeout,
    };
  }

  late final Map<String, dynamic> _json;

  /// The JSON schema and type descriptor for [OpenAIResponsesFields].
  static const SchemanticType<OpenAIResponsesFields> $schema =
      _OpenAIResponsesFieldsTypeFactory();

  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  String? get version {
    return _json['version'] as String?;
  }

  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  set version(String? value) {
    if (value == null) {
      _json.remove('version');
    } else {
      _json['version'] = value;
    }
  }

  /// Sampling temperature (0.0 - 2.0)
  double? get temperature {
    return (_json['temperature'] as num?)?.toDouble();
  }

  /// Sampling temperature (0.0 - 2.0)
  set temperature(double? value) {
    if (value == null) {
      _json.remove('temperature');
    } else {
      _json['temperature'] = value;
    }
  }

  /// Nucleus sampling (0.0 - 1.0)
  double? get topP {
    return (_json['topP'] as num?)?.toDouble();
  }

  /// Nucleus sampling (0.0 - 1.0)
  set topP(double? value) {
    if (value == null) {
      _json.remove('topP');
    } else {
      _json['topP'] = value;
    }
  }

  /// Maximum tokens to generate
  int? get maxTokens {
    return (_json['maxTokens'] as num?)?.toInt();
  }

  /// Maximum tokens to generate
  set maxTokens(int? value) {
    if (value == null) {
      _json.remove('maxTokens');
    } else {
      _json['maxTokens'] = value;
    }
  }

  /// User identifier for abuse detection
  String? get user {
    return _json['user'] as String?;
  }

  /// User identifier for abuse detection
  set user(String? value) {
    if (value == null) {
      _json.remove('user');
    } else {
      _json['user'] = value;
    }
  }

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  bool? get jsonMode {
    return _json['jsonMode'] as bool?;
  }

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  set jsonMode(bool? value) {
    if (value == null) {
      _json.remove('jsonMode');
    } else {
      _json['jsonMode'] = value;
    }
  }

  /// Visual detail level for images ('auto', 'low', 'high')
  String? get visualDetailLevel {
    return _json['visualDetailLevel'] as String?;
  }

  /// Visual detail level for images ('auto', 'low', 'high')
  set visualDetailLevel(String? value) {
    if (value == null) {
      _json.remove('visualDetailLevel');
    } else {
      _json['visualDetailLevel'] = value;
    }
  }

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  String? get reasoningEffort {
    return _json['reasoningEffort'] as String?;
  }

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  set reasoningEffort(String? value) {
    if (value == null) {
      _json.remove('reasoningEffort');
    } else {
      _json['reasoningEffort'] = value;
    }
  }

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  String? get verbosity {
    return _json['verbosity'] as String?;
  }

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  set verbosity(String? value) {
    if (value == null) {
      _json.remove('verbosity');
    } else {
      _json['verbosity'] = value;
    }
  }

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// [OpenAIResponsesOptions] sets `responses` unless given.
  String? get transport {
    return _json['transport'] as String?;
  }

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// [OpenAIResponsesOptions] sets `responses` unless given.
  set transport(String? value) {
    if (value == null) {
      _json.remove('transport');
    } else {
      _json['transport'] = value;
    }
  }

  /// Whether OpenAI keeps the response.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  bool? get store {
    return _json['store'] as bool?;
  }

  /// Whether OpenAI keeps the response.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  set store(bool? value) {
    if (value == null) {
      _json.remove('store');
    } else {
      _json['store'] = value;
    }
  }

  /// Continues from a response OpenAI stored.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  String? get previousResponseId {
    return _json['previousResponseId'] as String?;
  }

  /// Continues from a response OpenAI stored.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  set previousResponseId(String? value) {
    if (value == null) {
      _json.remove('previousResponseId');
    } else {
      _json['previousResponseId'] = value;
    }
  }

  /// Asks a reasoning model for a summary of its reasoning.
  String? get reasoningSummary {
    return _json['reasoningSummary'] as String?;
  }

  /// Asks a reasoning model for a summary of its reasoning.
  set reasoningSummary(String? value) {
    if (value == null) {
      _json.remove('reasoningSummary');
    } else {
      _json['reasoningSummary'] = value;
    }
  }

  /// Whether the reply must match the output schema exactly.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  bool? get strict {
    return _json['strict'] as bool?;
  }

  /// Whether the reply must match the output schema exactly.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  set strict(bool? value) {
    if (value == null) {
      _json.remove('strict');
    } else {
      _json['strict'] = value;
    }
  }

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  List<Map<String, dynamic>>? get tools {
    return (_json['tools'] as List?)?.cast<Map<String, dynamic>>();
  }

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  set tools(List<Map<String, dynamic>>? value) {
    if (value == null) {
      _json.remove('tools');
    } else {
      _json['tools'] = value;
    }
  }

  /// Request timeout in milliseconds.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  int? get timeout {
    return (_json['timeout'] as num?)?.toInt();
  }

  /// Request timeout in milliseconds.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  set timeout(int? value) {
    if (value == null) {
      _json.remove('timeout');
    } else {
      _json['timeout'] = value;
    }
  }

  @override
  String toString() {
    return _json.toString();
  }

  /// Serializes this [OpenAIResponsesFields] to a JSON map.
  Map<String, dynamic> toJson() {
    return _json;
  }
}

base class _OpenAIResponsesFieldsTypeFactory
    extends SchemanticType<OpenAIResponsesFields> {
  const _OpenAIResponsesFieldsTypeFactory();

  @override
  OpenAIResponsesFields parse(Object? json) {
    return OpenAIResponsesFields._(json as Map<String, dynamic>);
  }

  @override
  JsonSchemaMetadata get schemaMetadata => JsonSchemaMetadata(
    name: 'OpenAIResponsesFields',
    definition: <String, Object?>{
      'type': 'object',
      'properties': <String, Object?>{
        'version': <String, Object?>{'type': 'string'},
        'temperature': <String, Object?>{
          'type': 'number',
          'minimum': 0.0,
          'maximum': 2.0,
        },
        'topP': <String, Object?>{
          'type': 'number',
          'minimum': 0.0,
          'maximum': 1.0,
        },
        'maxTokens': <String, Object?>{'type': 'integer'},
        'user': <String, Object?>{'type': 'string'},
        'jsonMode': <String, Object?>{'type': 'boolean'},
        'visualDetailLevel': <String, Object?>{
          'type': 'string',
          'enum': ['auto', 'low', 'high'],
        },
        'reasoningEffort': <String, Object?>{
          'type': 'string',
          'enum': ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
        },
        'verbosity': <String, Object?>{
          'type': 'string',
          'enum': ['low', 'medium', 'high'],
        },
        'transport': <String, Object?>{
          'type': 'string',
          'enum': ['chat_completions', 'responses'],
        },
        'store': <String, Object?>{'type': 'boolean'},
        'previousResponseId': <String, Object?>{'type': 'string'},
        'reasoningSummary': <String, Object?>{
          'type': 'string',
          'enum': ['auto', 'concise', 'detailed'],
        },
        'strict': <String, Object?>{'type': 'boolean'},
        'tools': <String, Object?>{
          'type': 'array',
          'items': <String, Object?>{
            'type': 'object',
            'additionalProperties': <String, Object?>{},
          },
        },
        'timeout': <String, Object?>{'type': 'integer'},
      },
    },
    dependencies: [],
  );
}
