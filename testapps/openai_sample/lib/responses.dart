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

import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';

/// Defines a flow that asks a model only the Responses API serves.
///
/// `gpt-5.3-codex` goes to the Responses API by default, so a plain
/// `openAI.model()` reference works.
Flow<String, String, void, void> defineResponsesOnlyModelFlow(Genkit ai) {
  return ai.defineFlow(
    name: 'responsesOnlyModel',
    inputSchema: .string(
      defaultValue: 'Write a Dart function that reverses a string.',
    ),
    outputSchema: .string(),
    fn: (prompt, _) async {
      final response = await ai.generate(
        model: openAI.model('gpt-5.3-codex'),
        prompt: prompt,
      );
      return response.text;
    },
  );
}

/// Defines a flow that answers with OpenAI's built-in web search.
///
/// Built-in tools go in [OpenAIResponsesOptions.tools] as OpenAI's own tool
/// objects. Their calls come back as custom parts, which a later turn sends
/// back unchanged.
Flow<String, String, void, void> defineWebSearchFlow(Genkit ai) {
  return ai.defineFlow(
    name: 'webSearch',
    inputSchema: .string(
      defaultValue: 'What is the latest stable Dart SDK version?',
    ),
    outputSchema: .string(),
    fn: (question, _) async {
      final response = await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: question,
        config: OpenAIResponsesOptions(
          reasoningEffort: 'low',
          tools: [
            {'type': 'web_search'},
          ],
        ),
      );
      return response.text;
    },
  );
}

void main() {
  final ai = Genkit(
    plugins: [openAI(apiKey: Platform.environment['OPENAI_API_KEY'])],
  );

  defineResponsesOnlyModelFlow(ai);
  defineWebSearchFlow(ai);
}
