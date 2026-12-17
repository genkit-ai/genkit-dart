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

part of 'chat.dart';

// **************************************************************************
// SchemaGenerator
// **************************************************************************

/// Chat-specific options for OpenAI chat models.
base class OpenAIChatOptions {
  /// Creates a [OpenAIChatOptions] from a JSON map.
  factory OpenAIChatOptions.fromJson(Map<String, dynamic> json) =>
      $schema.parse(json);

  OpenAIChatOptions._(this._json);

  OpenAIChatOptions({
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
    };
  }

  late final Map<String, dynamic> _json;

  /// The JSON schema and type descriptor for [OpenAIChatOptions].
  static const SchemanticType<OpenAIChatOptions> $schema =
      _OpenAIChatOptionsTypeFactory();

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

  /// Stop sequences. Ignored on the `responses` transport.
  List<String>? get stop {
    return (_json['stop'] as List?)?.cast<String>();
  }

  /// Stop sequences. Ignored on the `responses` transport.
  set stop(List<String>? value) {
    if (value == null) {
      _json.remove('stop');
    } else {
      _json['stop'] = value;
    }
  }

  /// Presence penalty (-2.0 - 2.0). Ignored on the `responses` transport.
  double? get presencePenalty {
    return (_json['presencePenalty'] as num?)?.toDouble();
  }

  /// Presence penalty (-2.0 - 2.0). Ignored on the `responses` transport.
  set presencePenalty(double? value) {
    if (value == null) {
      _json.remove('presencePenalty');
    } else {
      _json['presencePenalty'] = value;
    }
  }

  /// Frequency penalty (-2.0 - 2.0). Ignored on the `responses` transport.
  double? get frequencyPenalty {
    return (_json['frequencyPenalty'] as num?)?.toDouble();
  }

  /// Frequency penalty (-2.0 - 2.0). Ignored on the `responses` transport.
  set frequencyPenalty(double? value) {
    if (value == null) {
      _json.remove('frequencyPenalty');
    } else {
      _json['frequencyPenalty'] = value;
    }
  }

  /// Seed for deterministic sampling. Ignored on the `responses` transport.
  int? get seed {
    return (_json['seed'] as num?)?.toInt();
  }

  /// Seed for deterministic sampling. Ignored on the `responses` transport.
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
  /// `responses`. Only the `openAI()` plugin serves `responses`.
  String? get transport {
    return _json['transport'] as String?;
  }

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// Unset, the plugin's `transport` option decides, then the model: on
  /// OpenAI's own host a model only the Responses API serves defaults to
  /// `responses`. Only the `openAI()` plugin serves `responses`.
  set transport(String? value) {
    if (value == null) {
      _json.remove('transport');
    } else {
      _json['transport'] = value;
    }
  }

  @override
  String toString() {
    return _json.toString();
  }

  /// Serializes this [OpenAIChatOptions] to a JSON map.
  Map<String, dynamic> toJson() {
    return _json;
  }
}

base class _OpenAIChatOptionsTypeFactory
    extends SchemanticType<OpenAIChatOptions> {
  const _OpenAIChatOptionsTypeFactory();

  @override
  OpenAIChatOptions parse(Object? json) {
    return OpenAIChatOptions._(json as Map<String, dynamic>);
  }

  @override
  JsonSchemaMetadata get schemaMetadata => JsonSchemaMetadata(
    name: 'OpenAIChatOptions',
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
      },
    },
    dependencies: [],
  );
}
