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

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/src/responses_response.dart';
import 'package:test/test.dart';

import 'responses_wire_client.dart';

ModelResponse _map(Map<String, dynamic> response, {bool unwrapRoot = false}) =>
    fromResponsesResponse(response, unwrapRoot: unwrapRoot, stored: false);

Matcher _throwsStatus(StatusCode status, [Object? message]) => throwsA(
  isA<GenkitException>()
      .having((e) => e.status, 'status', status)
      .having((e) => e.message, 'message', message ?? anything),
);

void main() {
  group('output items', () {
    test('reasoning and message', () {
      final response = _map(fixture('reasoning_message.json'));
      final [reasoning, text] = response.message!.content;
      expect(reasoning.isReasoning, isTrue);
      expect(reasoning.reasoning, startsWith('**Calculating multiplication**'));
      expect(text.text, '391');
      expect(response.text, '391');
      expect(response.finishReason, FinishReason.stop);
      expect(response.finishMessage, isNull);
    });

    test('one text part per output_text entry', () {
      final response = _map(
        responseJson(
          output: [
            messageItem(['a', 'b']),
          ],
        ),
      );
      expect(response.message!.content.map((p) => p.text), ['a', 'b']);
    });

    test('a reasoning item without a summary is a custom part', () {
      final response = _map(fixture('function_call.json'));
      final item =
          (fixture('function_call.json')['output'] as List).first as Map;
      final part = response.message!.content.first;
      expect(part.custom, {
        'openai': {'type': 'reasoning'},
      });
      expect(part.metadata, {
        'openai': {'item': item},
      });
    });

    test('an item with no Genkit equivalent is a custom part', () {
      final response = _map(fixture('web_search_incomplete.json'));
      final searches = response.message!.content.where(
        (p) => switch (p.custom?['openai']) {
          {'type': 'web_search_call'} => true,
          _ => false,
        },
      );
      expect(searches, hasLength(6));
      expect(response.text, isEmpty);
    });

    for (final type in [
      'computer_call',
      'local_shell_call',
      'shell_call',
      'apply_patch_call',
      'mcp_approval_request',
      'custom_tool_call',
    ]) {
      test('$type is unimplemented', () {
        expect(
          () => _map(
            responseJson(
              output: [
                messageItem('hi'),
                {'type': type, 'id': 'x_1'},
              ],
            ),
          ),
          _throwsStatus(StatusCode.unimplemented, contains(type)),
        );
      });
    }

    test(
      'a tool_search_call is unimplemented only when the app executes it',
      () {
        ModelResponse search(String? execution) => _map(
          responseJson(
            output: [
              {
                'type': 'tool_search_call',
                'id': 'ts_1',
                'execution': ?execution,
              },
              messageItem('hi'),
            ],
          ),
        );
        expect(
          () => search('client'),
          _throwsStatus(StatusCode.unimplemented, contains('tool_search_call')),
        );
        for (final execution in ['server', null]) {
          expect(search(execution).text, 'hi', reason: '$execution');
        }
      },
    );
  });

  group('a function call', () {
    final call = {
      'type': 'function_call',
      'id': 'fc_1',
      'call_id': 'call_1',
      'name': 'get_weather',
      'arguments': '{"city":"Paris"}',
      'status': 'completed',
    };

    test('that completed is a tool request', () {
      final response = _map(responseJson(output: [call]));
      expect(response.toolRequests.single.input, {'city': 'Paris'});
    });

    test('with no status in a completed response is a tool request', () {
      final response = _map(
        responseJson(output: [Map.of(call)..remove('status')]),
      );
      expect(response.toolRequests.single.input, {'city': 'Paris'});
    });

    test('in a cut-off response with no status is not a tool request', () {
      final response = _map(
        responseJson(
          incompleteDetails: {'reason': 'max_output_tokens'},
          output: [
            {...call, 'arguments': ''}..remove('status'),
          ],
        )..remove('status'),
      );
      expect(response.toolRequests, isEmpty);
      expect(response.finishReason, FinishReason.length);
    });

    test('in a response with no status is a tool request', () {
      final response = _map(responseJson(output: [call])..remove('status'));
      expect(response.toolRequests.single.input, {'city': 'Paris'});
      expect(response.finishReason, FinishReason.stop);
    });

    for (final (name, response) in [
      (
        'in a response that did not complete',
        responseJson(
          status: 'incomplete',
          incompleteDetails: {'reason': 'max_output_tokens'},
          output: [call],
        ),
      ),
      (
        'that did not complete',
        responseJson(
          output: [
            {...call, 'arguments': '{"city":', 'status': 'incomplete'},
          ],
        ),
      ),
      (
        'whose arguments are not a string',
        responseJson(
          output: [
            {
              ...call,
              'arguments': {'city': 'Paris'},
            },
          ],
        ),
      ),
      (
        'whose arguments are not JSON',
        responseJson(
          output: [
            {...call, 'arguments': '{"city":'},
          ],
        ),
      ),
    ]) {
      test('$name is a custom part holding the item', () {
        final part = _map(response).message!.content.single;
        expect(part.isToolRequest, isFalse);
        expect(part.custom, {
          'openai': {'type': 'function_call'},
        });
        expect(part.metadata, {
          'openai': {'item': (response['output'] as List).single},
        });
      });
    }

    test('that is a custom part keeps a wrapped reply beside it', () {
      final response = _map(
        responseJson(
          output: [
            messageItem('{"value": 5}'),
            {...call, 'status': 'incomplete'},
          ],
        ),
        unwrapRoot: true,
      );
      expect(response.text, '{"value": 5}');
    });
  });

  group('finish', () {
    test('a refusal is blocked, with the refusal as the message', () {
      final response = _map(
        responseJson(
          output: [
            {
              'id': 'msg_1',
              'type': 'message',
              'role': 'assistant',
              'status': 'completed',
              'content': [
                {'type': 'refusal', 'refusal': 'I cannot help with that.'},
              ],
            },
          ],
        ),
      );
      expect(response.finishReason, FinishReason.blocked);
      expect(response.finishMessage, 'I cannot help with that.');
      expect(response.message!.content, isEmpty);
      expect(response.text, isEmpty);
    });

    test('the token cap is length', () {
      final response = _map(fixture('web_search_incomplete.json'));
      expect(response.finishReason, FinishReason.length);
    });

    test('a content filter is blocked', () {
      final response = _map(
        responseJson(
          status: 'incomplete',
          incompleteDetails: {'reason': 'content_filter'},
        ),
      );
      expect(response.finishReason, FinishReason.blocked);
      expect(response.finishMessage, 'Response incomplete: content_filter.');
    });

    test('another incomplete reason is other', () {
      final response = _map(
        responseJson(
          status: 'incomplete',
          incompleteDetails: {'reason': 'something_new'},
        ),
      );
      expect(response.finishReason, FinishReason.other);
      expect(response.finishMessage, 'Response incomplete: something_new.');
    });

    test('an incomplete response without a reason says so', () {
      final response = _map(responseJson(status: 'incomplete'));
      expect(response.finishReason, FinishReason.other);
      expect(response.finishMessage, 'Response incomplete: no reason given.');
    });

    test('a response without a status is complete', () {
      final response = _map(responseJson()..remove('status'));
      expect(response.finishReason, FinishReason.stop);
      expect(response.text, 'ok');
    });

    test('a response with an error and no status throws', () {
      expect(
        () => _map({
          'error': {'code': 'server_error', 'message': 'Something broke.'},
        }),
        _throwsStatus(StatusCode.internal, contains('Something broke.')),
      );
    });

    test('a cut-off response without a status is not complete', () {
      final response = _map(
        responseJson(incompleteDetails: {'reason': 'something_new'})
          ..remove('status'),
      );
      expect(response.finishReason, FinishReason.other);
    });

    test('a cancelled response is aborted', () {
      final response = _map(responseJson(status: 'cancelled'));
      expect(response.finishReason, FinishReason.aborted);
      expect(response.finishMessage, 'Response cancelled.');
    });

    test('a failed response throws its error', () {
      expect(
        () => _map(
          responseJson(
            status: 'failed',
            output: [],
            error: {'code': 'server_error', 'message': 'Something broke.'},
          ),
        ),
        _throwsStatus(
          StatusCode.internal,
          allOf(contains('server_error'), contains('Something broke.')),
        ),
      );
    });

    for (final (code, status) in [
      ('rate_limit_exceeded', StatusCode.resourceExhausted),
      ('insufficient_quota', StatusCode.resourceExhausted),
      ('context_length_exceeded', StatusCode.invalidArgument),
      ('server_error', StatusCode.internal),
      ('vector_store_timeout', StatusCode.deadlineExceeded),
      ('invalid_prompt', StatusCode.invalidArgument),
      ('invalid_image', StatusCode.invalidArgument),
      ('image_content_policy_violation', StatusCode.invalidArgument),
      ('invalid_base64_image', StatusCode.invalidArgument),
      ('something_new', StatusCode.unknown),
      (null, StatusCode.unknown),
      (42, StatusCode.unknown),
    ]) {
      test('a failed response with code $code throws ${status.name}', () {
        expect(responsesFailureStatus(code), status);
        expect(
          () => _map(
            responseJson(
              status: 'failed',
              output: [],
              error: {'code': code, 'message': 'No.'},
            ),
          ),
          _throwsStatus(status),
        );
      });
    }

    test('an unfinished response throws', () {
      expect(
        () => _map(responseJson(status: 'in_progress', output: [])),
        _throwsStatus(StatusCode.internal),
      );
    });
  });

  test('usage carries reasoning and cached tokens', () {
    final usage = _map(
      responseJson(
        usage: {
          'input_tokens': 10,
          'input_tokens_details': {'cached_tokens': 4},
          'output_tokens': 7,
          'output_tokens_details': {'reasoning_tokens': 3},
          'total_tokens': 17,
        },
      ),
    ).usage!;
    expect(usage.inputTokens, 10);
    expect(usage.outputTokens, 7);
    expect(usage.totalTokens, 17);
    expect(usage.thoughtsTokens, 3);
    expect(usage.cachedContentTokens, 4);
  });

  test('raw is the response', () {
    final json = fixture('message_phase.json');
    expect(_map(json).raw, json);
  });

  test('a wrapped scalar reply is unwrapped', () {
    final response = _map(
      responseJson(output: [messageItem('{"value": 5}')]),
      unwrapRoot: true,
    );
    expect(response.text, '5');
  });
}
