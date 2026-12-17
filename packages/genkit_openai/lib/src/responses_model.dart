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

import 'chat.dart' as chat;
import 'responses_client.dart';
import 'responses_items.dart';
import 'responses_models.dart';
import 'responses_options.dart';
import 'responses_request.dart';
import 'responses_response.dart';
import 'schema_root.dart';

/// Config keys the Responses transport refuses: the plugin sets both itself.
const _reservedConfigKeys = ['stream', 'background'];

const _reasoningSummaries = ['auto', 'concise', 'detailed'];

/// Parses and checks a request's config for the Responses transport.
///
/// Throws INVALID_ARGUMENT for a key the plugin manages itself, a level the
/// API does not define, a timeout that is not positive, or a built-in tool
/// that is not a tool object or is one the app would have to run.
OpenAIModelOptions parseResponsesOptions(Map<String, dynamic>? config) {
  for (final key in _reservedConfigKeys) {
    if (config?.containsKey(key) ?? false) {
      throw GenkitException(
        '"$key" cannot be set in config on the responses transport.',
        status: StatusCode.invalidArgument,
      );
    }
  }
  _checkBuiltInTools(config?['tools']);
  final options = config == null
      ? OpenAIModelOptions()
      : OpenAIModelOptions.$schema.parse(config);
  chat.toReasoningEffort(options.reasoningEffort);
  chat.toVerbosity(options.verbosity);
  final summary = options.reasoningSummary;
  if (summary != null && !_reasoningSummaries.contains(summary)) {
    throw GenkitException(
      'Unknown reasoningSummary "$summary". Known values: '
      '${_reasoningSummaries.join(', ')}.',
      status: StatusCode.invalidArgument,
    );
  }
  final timeout = options.timeout;
  if (timeout != null && timeout <= 0) {
    throw GenkitException(
      'timeout must be a positive number of milliseconds; got $timeout.',
      status: StatusCode.invalidArgument,
    );
  }
  return options;
}

/// Built-in tool types whose calls the app must run and answer.
const _appRunToolTypes = {
  'custom',
  'computer',
  'computer_use_preview',
  'local_shell',
  'shell',
  'apply_patch',
};

void _checkBuiltInTools(Object? tools) {
  if (tools == null) return;
  if (tools is! List) {
    throw GenkitException(
      'tools must be a list of OpenAI tool objects.',
      status: StatusCode.invalidArgument,
    );
  }
  for (final tool in tools) {
    if (tool is! Map || tool['type'] is! String) {
      throw GenkitException(
        'Each entry in tools must be an OpenAI tool object with a "type"; '
        'got $tool.',
        status: StatusCode.invalidArgument,
      );
    }
    if (tool['type'] == 'function') {
      throw GenkitException(
        'Declare function tools as Genkit tools, not in config tools.',
        status: StatusCode.invalidArgument,
      );
    }
    if (_appRunToolTypes.contains(tool['type'])) {
      throw GenkitException(
        'Config tools of type "${tool['type']}" need the app to run them; '
        'the plugin does not.',
        status: StatusCode.invalidArgument,
      );
    }
    if (tool['execution'] == 'client') {
      throw GenkitException(
        'Config tools with execution: "client" need the app to run them; the '
        'plugin does not. Got one of type "${tool['type']}".',
        status: StatusCode.invalidArgument,
      );
    }
    if (tool['type'] == 'mcp' && tool['require_approval'] != 'never') {
      throw GenkitException(
        'Config tools of type "mcp" need require_approval: "never"; the '
        'plugin cannot answer an approval request.',
        status: StatusCode.invalidArgument,
      );
    }
  }
}

/// Serves [request] through the Responses API.
///
/// A streaming request streams text, reasoning summaries and tool requests
/// as they arrive. The final response is read from the stream's terminal
/// event, so it holds exactly what a non-streaming call would. A model that
/// does not stream answers in one chunk. [ownHost] says whether the catalog
/// of such models applies.
Future<ModelResponse> runResponses({
  required ResponsesClient client,
  required ModelRequest request,
  required OpenAIModelOptions options,
  required String wireModel,
  required bool objectSchemaRoot,
  required bool ownHost,
  required ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx,
}) async {
  final (:body, :unwrapRoot) = buildResponsesBody(
    wireModel: wireModel,
    request: request,
    options: options,
    objectSchemaRoot: objectSchemaRoot,
  );
  if (ctx.streamingRequested &&
      !(ownHost &&
          matchesCuratedModel(nonStreamingResponsesModels, wireModel))) {
    return _stream(client, body, ctx, unwrapRoot: unwrapRoot);
  }
  final response = fromResponsesResponse(
    await client.create(body),
    unwrapRoot: unwrapRoot,
    stored: body['store'] == true,
  );
  if (ctx.streamingRequested) {
    ctx.sendChunk(
      ModelResponseChunk(index: 0, content: response.message?.content ?? []),
    );
  }
  return response;
}

Future<ModelResponse> _stream(
  ResponsesClient client,
  Map<String, dynamic> body,
  ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx, {
  required bool unwrapRoot,
}) async {
  final unwrapper = unwrapRoot ? WrapperStreamUnwrapper() : null;
  void send(Part part) =>
      ctx.sendChunk(ModelResponseChunk(index: 0, content: [part]));
  void sendText(String text) {
    if (text.isNotEmpty) send(TextPart(text: text));
  }

  final calls = <Object?, ToolRequest>{};
  final argumentsSent = <Object?>{};
  void sendArguments(Object? index, ToolRequest call, Object? input) {
    argumentsSent.add(index);
    send(
      ToolRequestPart(
        toolRequest: ToolRequest(
          ref: call.ref,
          name: call.name,
          input: input,
          partial: true,
        ),
      ),
    );
  }

  Map<String, dynamic>? terminal;
  read:
  await for (final event in client.stream(body)) {
    switch (event['type']) {
      case 'response.output_text.delta':
        final delta = event['delta'] as String? ?? '';
        sendText(unwrapper == null ? delta : unwrapper.push(delta));
      case 'response.reasoning_summary_text.delta':
        send(ReasoningPart(reasoning: event['delta'] as String? ?? ''));
      case 'response.output_item.added':
        final item = event['item'];
        if (item is! Map || item['type'] != 'function_call') continue;
        // Text before a tool call is a preamble, not the output.
        if (unwrapper != null) sendText(unwrapper.passThrough());
        final call = ToolRequest(
          ref: item['call_id'] as String?,
          name: item['name'] as String? ?? '',
          partial: true,
        );
        calls[event['output_index']] = call;
        send(ToolRequestPart(toolRequest: call));
      case 'response.function_call_arguments.done':
        final index = event['output_index'];
        final call = calls[index];
        final arguments = event['arguments'] ?? '';
        if (call == null ||
            argumentsSent.contains(index) ||
            arguments is! String) {
          continue;
        }
        final Object? input;
        try {
          input = decodeToolArguments(arguments, name: call.name);
        } on GenkitException {
          // Possibly cut off by the token cap: output_item.done decides by its
          // status.
          continue;
        }
        sendArguments(index, call, input);
      case 'response.output_item.done':
        final index = event['output_index'];
        final item = event['item'];
        if (item is! Map) continue;
        switch (item['type']) {
          case 'function_call' when !argumentsSent.contains(index):
            final arguments = functionCallInput(item.cast<String, dynamic>());
            if (arguments == null) continue;
            final call =
                calls[index] ??
                ToolRequest(
                  ref: item['call_id'] as String?,
                  name: item['name'] as String? ?? '',
                );
            sendArguments(index, call, arguments.input);
          case 'image_generation_call'
              when item['result'] is String &&
                  (item['result'] as String).isNotEmpty:
            send(imagePart(item.cast<String, dynamic>()));
        }
      case 'response.completed' ||
          'response.incomplete' ||
          'response.failed' ||
          'response.cancelled':
        final response = event['response'];
        if (response is! Map) {
          throw GenkitException(
            'The ${event['type']} event holds no response object.',
            status: StatusCode.internal,
            details: jsonEncode(event),
          );
        }
        terminal = {
          ...response.cast<String, dynamic>(),
          // The event's name says how the response ended.
          'status':
              response['status'] ??
              (event['type'] as String).substring('response.'.length),
        };
        // The response is complete: a connection that then breaks or stays
        // open must not fail or hold up the call.
        break read;
    }
  }
  if (terminal == null) {
    throw GenkitException(
      'The response stream ended before the response completed.',
      status: StatusCode.unavailable,
    );
  }
  final response = fromResponsesResponse(
    terminal,
    unwrapRoot: unwrapRoot,
    stored: body['store'] == true,
  );
  if (unwrapper != null) sendText(unwrapper.flush());
  return response;
}
