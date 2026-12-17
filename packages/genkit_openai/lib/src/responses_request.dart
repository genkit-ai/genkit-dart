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

import 'dart:convert';

import 'package:genkit/plugin.dart';
import 'package:logging/logging.dart';
import 'package:schemantic/schemantic.dart';

import 'chat.dart' as chat;
import 'converters.dart';
import 'responses_items.dart';
import 'responses_options.dart';
import 'schema_root.dart';

final _logger = Logger('genkit_openai');

/// The request body for `POST /responses`, and whether the reply's text has
/// to be unwrapped from a schema root wrapper.
///
/// [objectSchemaRoot] is the provider's `objectSchemaRoot`.
({Map<String, dynamic> body, bool unwrapRoot}) buildResponsesBody({
  required String wireModel,
  required ModelRequest request,
  required OpenAIModelOptions options,
  required bool objectSchemaRoot,
}) {
  _warnChatOnlyOptions(options);
  final output = request.output;
  final unwrapRoot = chat.needsRootWrapper(
    format: output?.format,
    contentType: output?.contentType,
    schema: output?.schema,
    objectSchemaRoot: objectSchemaRoot,
  );

  final messages = request.messages;
  final leadingSystem = messages.takeWhile((m) => m.role == Role.system);
  final instructions = leadingSystem
      .map(_systemText)
      .where((text) => text.isNotEmpty)
      .join('\n\n');

  final store = options.store ?? false;
  final input = withoutRepeatedIds([
    for (final message in messages.skip(leadingSystem.length))
      ..._inputItems(message, options.visualDetailLevel, stateless: !store),
  ]);
  final tools = [
    for (final tool in request.tools ?? const <ToolDefinition>[])
      {
        'type': 'function',
        'name': tool.name,
        'description': tool.description,
        'parameters': GenkitConverter.toolParameters(tool),
        // The API defaults to strict; Chat Completions sends function tools
        // without it, which is non-strict.
        'strict': false,
      },
  ];

  final reasoning = {
    'effort': ?options.reasoningEffort,
    'summary': ?options.reasoningSummary,
  };
  final text = {
    'format': ?_textFormat(request, options, wrapRoot: unwrapRoot),
    'verbosity': ?options.verbosity,
  };

  return (
    body: {
      'model': wireModel,
      'store': store,
      if (instructions.isNotEmpty) 'instructions': instructions,
      'input': input,
      'max_output_tokens': ?options.maxTokens,
      'temperature': ?options.temperature,
      'top_p': ?options.topP,
      'user': ?options.user,
      if (reasoning.isNotEmpty) 'reasoning': reasoning,
      if (text.isNotEmpty) 'text': text,
      if (tools.isNotEmpty) ...{
        'tools': tools,
        'tool_choice': ?_toolChoice(request),
      },
    },
    unwrapRoot: unwrapRoot,
  );
}

/// The `tool_choice` for [request], or null to leave it unset.
///
/// `required` becomes `auto` once the model has had a tool's response since
/// its last turn: otherwise it must call a tool again, and the tool loop
/// never ends.
String? _toolChoice(ModelRequest request) {
  final choice = request.toolChoice;
  switch (choice) {
    case null:
      return null;
    case ToolChoice.auto || ToolChoice.none:
      return choice.value;
    case ToolChoice.required:
      final messages = request.messages;
      final lastModel = messages.lastIndexWhere((m) => m.role == Role.model);
      final answered = messages
          .skip(lastModel + 1)
          .any((m) => m.content.any((part) => part.isToolResponse));
      return answered ? 'auto' : 'required';
  }
  throw GenkitException(
    'Unknown toolChoice "${choice.value}". Use auto, required or none.',
    status: StatusCode.invalidArgument,
  );
}

/// Warns about the options in [options] that only Chat Completions takes.
void _warnChatOnlyOptions(OpenAIModelOptions options) {
  final keys = [
    if (options.stop != null) 'stop',
    if (options.presencePenalty != null) 'presencePenalty',
    if (options.frequencyPenalty != null) 'frequencyPenalty',
    if (options.seed != null) 'seed',
  ];
  if (keys.isEmpty) return;
  _logger.warning(
    'Dropping ${keys.join(', ')} from the request: the Responses API has no '
    'such setting.',
  );
}

/// The `text.format` for [request]'s output config, or null for none.
Map<String, dynamic>? _textFormat(
  ModelRequest request,
  OpenAIModelOptions options, {
  required bool wrapRoot,
}) {
  final output = request.output;
  if (chat.isJsonStructuredOutput(output?.format, output?.contentType)) {
    final schema = output?.schema;
    if (schema == null) return {'type': 'json_object'};
    final flat = schema.flatten(refStrategy: .bestEffort);
    return {
      'type': 'json_schema',
      'name': 'output',
      'schema': wrapRoot ? wrapSchemaRoot(flat) : flat,
      // The API defaults to strict, which rejects schemas with optional
      // properties; Chat Completions sends `strict: false` for the same
      // schemas.
      'strict': options.strict ?? false,
    };
  }
  if (output?.format == 'text') return {'type': 'text'};
  if (options.jsonMode == true) return {'type': 'json_object'};
  return null;
}

/// The input items for one message after the leading system messages.
List<Map<String, dynamic>> _inputItems(
  Message message,
  String? visualDetailLevel, {
  required bool stateless,
}) {
  switch (message.role) {
    case Role.system:
      final text = _systemText(message);
      return [
        if (text.isNotEmpty) {'role': 'developer', 'content': text},
      ];
    case Role.user:
      return [
        {
          'role': 'user',
          'content': [
            for (final part in message.content)
              if (!_isPlaceholder(part)) _userContent(part, visualDetailLevel),
          ],
        },
      ];
    case Role.model:
      return itemsOfModelMessage(message, stateless: stateless);
    case Role.tool:
      return [
        for (final part in message.content)
          if (part.toolResponse case final response?) _toolOutput(response),
      ];
  }
  throw GenkitException(
    'Unsupported role: ${message.role.value}',
    status: StatusCode.invalidArgument,
  );
}

/// The text of a system [message].
///
/// Throws INVALID_ARGUMENT for any other part: the API takes system input as
/// text only.
String _systemText(Message message) {
  for (final part in message.content) {
    if (part.isText || _isPlaceholder(part)) continue;
    throw GenkitException(
      'System messages may only contain text on the responses transport; got '
      'a part with ${part.toJson().keys.join(', ')}.',
      status: StatusCode.invalidArgument,
    );
  }
  return message.text;
}

/// Whether [part] is what Genkit leaves in a rendered prompt for a
/// `{{section}}` helper. It holds nothing to send.
bool _isPlaceholder(Part part) => switch (part.toJson()['data']) {
  {'pending': true} => true,
  _ => false,
};

/// One content entry of a user message.
Map<String, dynamic> _userContent(Part part, String? visualDetailLevel) {
  if (part.isText) return {'type': 'input_text', 'text': part.text};
  final media = part.media;
  if (media == null) {
    throw GenkitException(
      'The responses transport takes text and media in user messages; got '
      '${jsonEncode(part.toJson())}.',
      status: StatusCode.invalidArgument,
    );
  }
  final mimeType = GenkitConverter.mimeTypeOf(media);
  final lowerMimeType = mimeType.toLowerCase();
  if (lowerMimeType.startsWith('audio/') ||
      lowerMimeType.startsWith('video/')) {
    throw GenkitException(
      'The responses transport does not accept $mimeType input. Send text, '
      'images or files.',
      status: StatusCode.invalidArgument,
    );
  }
  final isData = media.url.startsWith('data:');
  if (isData && !GenkitConverter.isBase64DataUrl(media.url)) {
    throw GenkitException(
      'Only base64 data URLs can be sent inline; got a $mimeType data '
      'URL without ";base64". Encode the data as base64 '
      '("data:$mimeType;base64,...").',
      status: StatusCode.invalidArgument,
    );
  }
  if (lowerMimeType.startsWith('image/')) {
    return {
      'type': 'input_image',
      'image_url': media.url,
      'detail': visualDetailLevel ?? 'auto',
    };
  }
  if (isData) {
    return {
      'type': 'input_file',
      'filename': GenkitConverter.filenameForMimeType(mimeType),
      'file_data': media.url,
    };
  }
  return {'type': 'input_file', 'file_url': media.url};
}

/// The `function_call_output` item for a tool's [response].
Map<String, dynamic> _toolOutput(ToolResponse response) {
  final ref = response.ref;
  if (ref == null || ref.isEmpty) {
    throw GenkitException(
      'A tool response needs a ref to be sent to the Responses API.',
      status: StatusCode.invalidArgument,
    );
  }
  if (response.content?.isNotEmpty ?? false) {
    _logger.warning(
      'Tool "${response.name}" returned multipart content, but a Responses '
      'API tool output here carries text only. Dropping '
      '${response.content!.length} content part(s); only the structured '
      'output is sent.',
    );
  }
  final output = response.output;
  return {
    'type': 'function_call_output',
    'call_id': ref,
    'output': output is String ? output : jsonEncode(output),
  };
}
