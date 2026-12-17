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

import 'chat.dart' as chat;
import 'responses_client.dart';
import 'responses_options.dart';
import 'responses_request.dart';
import 'responses_response.dart';

/// Config keys the Responses transport refuses: the plugin sets both itself.
const _reservedConfigKeys = ['stream', 'background'];

const _reasoningSummaries = ['auto', 'concise', 'detailed'];

/// Parses and checks a request's config for the Responses transport.
///
/// Throws INVALID_ARGUMENT for a key the plugin manages itself, a level the
/// API does not define, or a timeout that is not positive.
OpenAIModelOptions parseResponsesOptions(Map<String, dynamic>? config) {
  for (final key in _reservedConfigKeys) {
    if (config?.containsKey(key) ?? false) {
      throw GenkitException(
        '"$key" cannot be set in config on the responses transport.',
        status: StatusCode.invalidArgument,
      );
    }
  }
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

/// Serves [request] through the Responses API.
///
/// A streaming caller gets the whole reply as one chunk.
Future<ModelResponse> runResponses({
  required ResponsesClient client,
  required ModelRequest request,
  required OpenAIModelOptions options,
  required String wireModel,
  required bool objectSchemaRoot,
  required ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx,
}) async {
  if (request.tools?.isNotEmpty ?? false) {
    throw GenkitException(
      'Tool calling is not supported on the responses transport yet.',
      status: StatusCode.unimplemented,
    );
  }
  final (:body, :unwrapRoot) = buildResponsesBody(
    wireModel: wireModel,
    request: request,
    options: options,
    objectSchemaRoot: objectSchemaRoot,
  );
  final response = fromResponsesResponse(
    await client.create(body),
    unwrapRoot: unwrapRoot,
  );
  if (ctx.streamingRequested) {
    ctx.sendChunk(
      ModelResponseChunk(index: 0, content: response.message?.content ?? []),
    );
  }
  return response;
}
