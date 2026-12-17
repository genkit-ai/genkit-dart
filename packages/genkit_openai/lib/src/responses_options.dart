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
import 'package:schemantic/schemantic.dart';

import 'responses_models.dart';

part 'responses_options.g.dart';

/// Which OpenAI API serves a chat model request.
final class OpenAITransport {
  const OpenAITransport._(this.wireName);

  /// The value of the `transport` config key.
  final String wireName;

  /// Chat Completions, `POST /chat/completions`.
  static const chatCompletions = OpenAITransport._('chat_completions');

  /// Responses, `POST /responses`.
  static const responses = OpenAITransport._('responses');

  /// Every transport.
  static const values = [chatCompletions, responses];

  @override
  String toString() => 'OpenAITransport.$wireName';
}

/// Options for an OpenAI chat model that either transport can serve.
///
/// The options of both transports in one schema. `stop`, `presencePenalty`,
/// `frequencyPenalty` and `seed` are Chat Completions settings and a Responses
/// request does not send them. `store`, `strict` and `timeout` are Responses
/// settings and a Chat Completions request does not send them. A Chat
/// Completions request refuses `previousResponseId`, `reasoningSummary` and a
/// non-empty `tools` config key with INVALID_ARGUMENT.
@Schema()
abstract class $OpenAIModelOptions {
  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  String? get version;

  /// Sampling temperature (0.0 - 2.0)
  @DoubleField(minimum: 0.0, maximum: 2.0)
  double? get temperature;

  /// Nucleus sampling (0.0 - 1.0)
  @DoubleField(minimum: 0.0, maximum: 1.0)
  double? get topP;

  /// Maximum tokens to generate
  int? get maxTokens;

  /// Stop sequences. Chat Completions only.
  List<String>? get stop;

  /// Presence penalty (-2.0 - 2.0). Chat Completions only.
  @DoubleField(minimum: -2.0, maximum: 2.0)
  double? get presencePenalty;

  /// Frequency penalty (-2.0 - 2.0). Chat Completions only.
  @DoubleField(minimum: -2.0, maximum: 2.0)
  double? get frequencyPenalty;

  /// Seed for deterministic sampling. Chat Completions only.
  int? get seed;

  /// User identifier for abuse detection
  String? get user;

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  bool? get jsonMode;

  /// Visual detail level for images ('auto', 'low', 'high')
  @StringField(enumValues: ['auto', 'low', 'high'])
  String? get visualDetailLevel;

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  @StringField(
    enumValues: ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
  )
  String? get reasoningEffort;

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  @StringField(enumValues: ['low', 'medium', 'high'])
  String? get verbosity;

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// Unset, the plugin's `transport` option decides, then the model: on
  /// OpenAI's own host a model only the Responses API serves defaults to
  /// `responses`.
  @StringField(enumValues: ['chat_completions', 'responses'])
  String? get transport;

  /// Whether OpenAI keeps the response. Responses transport only.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  bool? get store;

  /// Continues from a response OpenAI stored. Responses transport only.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  String? get previousResponseId;

  /// Asks a reasoning model for a summary of its reasoning. Responses
  /// transport only.
  @StringField(enumValues: ['auto', 'concise', 'detailed'])
  String? get reasoningSummary;

  /// Whether the reply must match the output schema exactly. Responses
  /// transport only.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  bool? get strict;

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`. Responses
  /// transport only.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  List<Map<String, dynamic>>? get tools;

  /// Request timeout in milliseconds. Responses transport only.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  int? get timeout;
}

/// The fields of [OpenAIResponsesOptions].
@Schema()
abstract class $OpenAIResponsesFields {
  /// Model version override (e.g., 'gpt-4o-2024-08-06')
  String? get version;

  /// Sampling temperature (0.0 - 2.0)
  @DoubleField(minimum: 0.0, maximum: 2.0)
  double? get temperature;

  /// Nucleus sampling (0.0 - 1.0)
  @DoubleField(minimum: 0.0, maximum: 1.0)
  double? get topP;

  /// Maximum tokens to generate
  int? get maxTokens;

  /// User identifier for abuse detection
  String? get user;

  /// Forces `{"type": "json_object"}` on the request.
  ///
  /// Only consulted when Genkit's own output config says nothing about the
  /// format. Any explicit `outputFormat` wins, including `'text'`, which
  /// suppresses this rather than conflicting with it; `outputSchema` wins too
  /// and additionally constrains the shape.
  ///
  /// OpenAI rejects json_object unless the conversation also asks for JSON, so
  /// the prompt must say so. Prefer `outputSchema` where the shape is known.
  bool? get jsonMode;

  /// Visual detail level for images ('auto', 'low', 'high')
  @StringField(enumValues: ['auto', 'low', 'high'])
  String? get visualDetailLevel;

  /// How hard a reasoning model should think before answering.
  ///
  /// Which levels are accepted varies by model and host. A level newer than
  /// `openai_dart` needs an SDK bump.
  @StringField(
    enumValues: ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'],
  )
  String? get reasoningEffort;

  /// How much the model should say in its answer.
  ///
  /// A GPT-5-family parameter, and unrelated to [reasoningEffort]: this
  /// shortens or lengthens the reply, not the thinking behind it.
  @StringField(enumValues: ['low', 'medium', 'high'])
  String? get verbosity;

  /// Which API serves the request: `chat_completions` or `responses`.
  ///
  /// [OpenAIResponsesOptions] sets `responses` unless given.
  @StringField(enumValues: ['chat_completions', 'responses'])
  String? get transport;

  /// Whether OpenAI keeps the response.
  ///
  /// Unset, the response is not stored, unless [previousResponseId] is set.
  ///
  /// With `true` and no [previousResponseId], the request continues from the
  /// newest stored model message in the history. Only the leading system
  /// messages and the messages after it are sent, so edits to earlier
  /// messages have no effect. With no such message the whole history is sent.
  bool? get store;

  /// Continues from a response OpenAI stored.
  ///
  /// When the history holds the model message with this id, the newest stored
  /// model message after it, else that message, is the chain point, so a
  /// tool loop continues from its newest turn. Only the messages after the
  /// chain point are sent; the server holds the rest. Otherwise the whole
  /// history is sent.
  String? get previousResponseId;

  /// Asks a reasoning model for a summary of its reasoning.
  @StringField(enumValues: ['auto', 'concise', 'detailed'])
  String? get reasoningSummary;

  /// Whether the reply must match the output schema exactly.
  ///
  /// Unset, the schema guides the reply but is not enforced, as on Chat
  /// Completions. Strict mode needs every property listed in `required` and
  /// `additionalProperties: false` on every object.
  bool? get strict;

  /// OpenAI built-in tools, as the API's own tool objects, sent as given:
  /// `{'type': 'web_search'}`, `{'type': 'image_generation'}`.
  ///
  /// Declare function tools as Genkit tools; a `function` entry is refused,
  /// and so is one with `execution: 'client'`, which the app would have to run.
  List<Map<String, dynamic>>? get tools;

  /// Request timeout in milliseconds.
  ///
  /// Unset, ten minutes. For a streamed request it bounds the wait for the
  /// response to start.
  int? get timeout;
}

/// Options for a request the Responses API serves, with [transport] set to
/// `responses` unless given.
final class OpenAIResponsesOptions extends OpenAIResponsesFields {
  /// Creates options for the Responses transport.
  OpenAIResponsesOptions({
    super.version,
    super.temperature,
    super.topP,
    super.maxTokens,
    super.user,
    super.jsonMode,
    super.visualDetailLevel,
    super.reasoningEffort,
    super.verbosity,
    super.store,
    super.previousResponseId,
    super.reasoningSummary,
    super.strict,
    super.tools,
    super.timeout,
    String? transport,
  }) : super(transport: transport ?? OpenAITransport.responses.wireName);

  OpenAIResponsesOptions._fromJson(super.json) : super._();

  /// The JSON schema and type descriptor for [OpenAIResponsesOptions].
  // The pin lives in this type, not only in a model reference's config:
  // core uses a reference's config only when the request has none.
  static final SchemanticType<OpenAIResponsesOptions> $schema =
      SchemanticType.from(
        jsonSchema: OpenAIResponsesFields.$schema.jsonSchema(),
        parse: (json) {
          final map = (json as Map).cast<String, dynamic>();
          return OpenAIResponsesOptions._fromJson({
            ...map,
            'transport': map['transport'] ?? OpenAITransport.responses.wireName,
          });
        },
      );
}

/// Responses transport config keys with no Chat Completions meaning, which a
/// Chat Completions request refuses rather than drops.
const responsesOnlyConfigKeys = <String>[
  'previousResponseId',
  'reasoningSummary',
  'tools',
];

/// Responses transport config keys that a Chat Completions request ignores
/// with a warning.
const responsesTransportConfigKeys = <String>['store', 'strict', 'timeout'];

/// Resolves the transport for one request.
///
/// In order: [requestValue] (the request's `transport` config value), then
/// [pluginDefault], then the model: `responses` for a model in
/// [responsesOnlyModels] when [curatedDefault] holds (the plugin dials
/// OpenAI's own host), else `chat_completions`.
/// [wireModel] is the model that will answer, so a `version` override counts.
///
/// Throws INVALID_ARGUMENT for a request value that is not exactly one of the
/// transports' names.
OpenAITransport resolveTransport({
  required Object? requestValue,
  required OpenAITransport? pluginDefault,
  required String wireModel,
  required bool curatedDefault,
}) {
  if (requestValue != null) {
    for (final transport in OpenAITransport.values) {
      if (requestValue == transport.wireName) return transport;
    }
    throw GenkitException(
      'Unknown transport "$requestValue". Use "chat_completions" or '
      '"responses".',
      status: StatusCode.invalidArgument,
    );
  }
  if (pluginDefault != null) return pluginDefault;
  if (curatedDefault && matchesCuratedModel(responsesOnlyModels, wireModel)) {
    return OpenAITransport.responses;
  }
  return OpenAITransport.chatCompletions;
}
