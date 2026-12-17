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

import 'package:genkit_openai/src/responses_models.dart';
import 'package:test/test.dart';

void main() {
  group('curated Responses data', () {
    test('responsesOnlyModels holds exactly the curated ids', () {
      expect(responsesOnlyModels, {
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
      });
    });

    test('nonStreamingResponsesModels holds exactly the curated ids', () {
      expect(nonStreamingResponsesModels, {'o1-pro', 'o3-pro'});
    });

    test('chatToolsUnsupportedModels holds exactly the curated ids', () {
      expect(chatToolsUnsupportedModels, {
        'gpt-6-astra',
        'gpt-6.1-sol',
        'gpt-6-astra-healthcare',
        'gpt-6.1-sol-healthcare',
      });
    });

    test('callerActionItemTypes holds exactly the deny-list', () {
      expect(callerActionItemTypes, {
        'computer_call',
        'local_shell_call',
        'shell_call',
        'apply_patch_call',
        'mcp_approval_request',
        'custom_tool_call',
      });
    });
  });

  group('matchesCuratedModel', () {
    test('matches an id and its suffixed forms, in any case', () {
      for (final name in [
        'o3-pro',
        'o3-pro-2025-06-10',
        'gpt-5-pro-preview',
        'O3-PRO',
        'ft:o3-pro:acme:custom:abc123',
        'ft:o3-pro-2025-06-10:acme::abc123',
      ]) {
        expect(matchesCuratedModel(responsesOnlyModels, name), isTrue);
      }
    });

    test('does not match a different model', () {
      for (final name in [
        'o3',
        'gpt-5',
        'gpt-5-pro2',
        'gpt-5.4-nano',
        'ft:gpt-5.4-nano:acme:o3-pro:abc123',
        'ft:o3:acme::abc123',
      ]) {
        expect(matchesCuratedModel(responsesOnlyModels, name), isFalse);
      }
    });
  });
}
