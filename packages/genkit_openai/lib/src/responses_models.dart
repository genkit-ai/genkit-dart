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

/// Curated per-model data for the Responses API transport.
///
/// Routing matches only the ids in [responsesOnlyModels] and their suffixed or
/// fine-tuned forms: no other model goes to the Responses API by default, and
/// an explicit `transport` always wins.
library;

/// Models only the Responses API serves.
///
/// On OpenAI's own host these default to the `responses` transport.
const responsesOnlyModels = <String>{
  'gpt-5-pro',
  'gpt-5.2-pro',
  'gpt-5.4-pro',
  'gpt-5.5-pro',
  'gpt-5-codex',
  'gpt-5.1-codex',
  'gpt-5.1-codex-mini',
  'gpt-5.1-codex-max',
  'gpt-5.2-codex',
  'gpt-5.3-codex',
  'codex-mini-latest',
  'o1-pro',
  'o3-pro',
  'gpt-5.6-cyber',
};

/// Responses models that reject `stream: true`. A streaming request to one
/// is sent without it and answered in one chunk.
const nonStreamingResponsesModels = <String>{'o1-pro', 'o3-pro'};

/// Models both transports serve that take function tools on the Responses
/// API only. Exact ids, not prefixes.
const chatToolsUnsupportedModels = <String>{
  'gpt-6-astra',
  'gpt-6.1-sol',
  'gpt-6-astra-healthcare',
  'gpt-6.1-sol-healthcare',
};

/// Output item types that need an action from the caller, which the plugin
/// cannot take. A response holding one fails rather than dropping it.
const callerActionItemTypes = <String>{
  'computer_call',
  'local_shell_call',
  'shell_call',
  'apply_patch_call',
  'mcp_approval_request',
  'custom_tool_call',
};

/// Whether [host] is one of OpenAI's own API hosts, where the curated data
/// applies: `api.openai.com` or a regional host under it, such as
/// `eu.api.openai.com`.
bool isOpenAIHost(String host) =>
    host == 'api.openai.com' || host.endsWith('.api.openai.com');

/// Whether [name] is one of [bases], or a suffixed form of one such as a
/// dated snapshot (`gpt-5.5-pro-2026-04-23`). Case-insensitive.
///
/// A fine-tuned id (`ft:gpt-5.5-pro:org:name:id`) matches as its base model.
bool matchesCuratedModel(Set<String> bases, String name) {
  var id = name.toLowerCase();
  if (id.startsWith('ft:')) id = id.substring(3).split(':').first;
  return bases.any((base) => id == base || id.startsWith('$base-'));
}
