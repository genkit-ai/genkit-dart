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

import 'dart:async';
import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:genkit_openai/genkit_openai.dart';
import 'package:genkit_openai/src/responses_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'responses_wire_client.dart';

http.Response _reply(int status, Object body, [Map<String, String>? headers]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json', ...?headers},
    );

Map<String, dynamic> _error(String message, {String? code, String? type}) => {
  'error': {'message': message, 'code': code, 'type': type},
};

void main() {
  group('endpoint and headers', () {
    Future<http.BaseRequest> requestFor({String? baseUrl}) async {
      late http.BaseRequest seen;
      final ai = Genkit(
        isDevEnv: false,
        plugins: [
          openAI(
            apiKey: 'test-key',
            baseUrl: baseUrl,
            headers: {'X-Extra': 'yes'},
            httpClient: MockClient((request) async {
              seen = request;
              return _reply(200, responseJson());
            }),
          ),
        ],
      );
      addTearDown(ai.shutdown);
      await ai.generate(
        model: openAI.responsesModel('gpt-5.4-nano'),
        prompt: 'hi',
      );
      return seen;
    }

    test('OpenAI by default', () async {
      final request = await requestFor();
      expect(request.url.toString(), 'https://api.openai.com/v1/responses');
      expect(request.method, 'POST');
      expect(request.headers['Authorization'], 'Bearer test-key');
      expect(request.headers['X-Extra'], 'yes');
      expect(request.headers['Content-Type'], startsWith('application/json'));
    });

    test('a base URL keeps its path', () async {
      final request = await requestFor(
        baseUrl: 'https://gateway.example.com/openai/v1/',
      );
      expect(
        request.url.toString(),
        'https://gateway.example.com/openai/v1/responses',
      );
    });
  });

  group('ResponsesClient.create', () {
    late List<Duration> delays;
    late int sent;

    ResponsesClient client(
      FutureOr<http.Response> Function(int attempt) reply, {
      Duration timeout = ResponsesClient.defaultTimeout,
    }) {
      delays = [];
      sent = 0;
      return ResponsesClient(
        httpClient: MockClient((request) async => reply(sent++)),
        endpoint: Uri.parse('https://api.openai.com/v1/responses'),
        headers: const {},
        timeout: timeout,
        delay: (d) async => delays.add(d),
      );
    }

    Matcher throwsStatus(StatusCode status, [Object? message]) => throwsA(
      isA<GenkitException>()
          .having((e) => e.status, 'status', status)
          .having((e) => e.message, 'message', message ?? anything),
    );

    test('returns the decoded response', () async {
      expect(await client((_) => _reply(200, {'id': 'resp_1'})).create({}), {
        'id': 'resp_1',
      });
    });

    test('decodes a body without a content type as UTF-8', () async {
      final body = {'id': 'resp_1', 'text': 'héllo ✓'};
      final reply = http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      expect(await client((_) => reply).create({}), body);
    });

    test('maps an error status and keeps the body', () async {
      final body = _error('Bad model.', code: 'model_not_found');
      await expectLater(
        client((_) => _reply(404, body)).create({}),
        throwsA(
          isA<GenkitException>()
              .having((e) => e.status, 'status', StatusCode.notFound)
              .having((e) => e.message, 'message', contains('Bad model.'))
              .having((e) => e.details, 'details', jsonEncode(body)),
        ),
      );
      expect(sent, 1);
    });

    test('retries a rate limit, honouring Retry-After', () async {
      final result = await client(
        (attempt) => attempt < 2
            ? _reply(429, _error('Slow down.'), {'retry-after': '3'})
            : _reply(200, {'id': 'resp_1'}),
      ).create({});
      expect(result, {'id': 'resp_1'});
      expect(delays, [const Duration(seconds: 3), const Duration(seconds: 3)]);
    });

    test('backs off when Retry-After is not finite', () async {
      final result = await client(
        (attempt) => attempt < 1
            ? _reply(429, _error('Slow down.'), {'retry-after': 'Infinity'})
            : _reply(200, {'id': 'resp_1'}),
      ).create({});
      expect(result, {'id': 'resp_1'});
      expect(delays.single, greaterThanOrEqualTo(const Duration(seconds: 1)));
      expect(
        delays.single,
        lessThanOrEqualTo(const Duration(seconds: 1) * 1.1),
      );
    });

    test('backs off without Retry-After, then gives up', () async {
      await expectLater(
        client((_) => _reply(429, _error('Slow down.'))).create({}),
        throwsStatus(StatusCode.resourceExhausted),
      );
      expect(sent, ResponsesClient.maxRetries + 1);
      expect(delays, hasLength(ResponsesClient.maxRetries));
      for (final (i, delay) in delays.indexed) {
        final base = const Duration(seconds: 1) * (1 << i);
        expect(delay, greaterThanOrEqualTo(base));
        expect(delay, lessThanOrEqualTo(base * 1.1));
      }
    });

    test('does not retry an exhausted quota', () async {
      await expectLater(
        client(
          (_) => _reply(429, _error('No credit.', type: 'insufficient_quota')),
        ).create({}),
        throwsStatus(StatusCode.resourceExhausted, contains('No credit.')),
      );
      expect(sent, 1);
    });

    test('does not retry a server error', () async {
      await expectLater(
        client((_) => _reply(500, _error('Oops.'))).create({}),
        throwsStatus(StatusCode.internal),
      );
      expect(sent, 1);
    });

    test('times out', () async {
      await expectLater(
        client(
          (_) => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 10),
        ).create({}),
        throwsStatus(StatusCode.deadlineExceeded),
      );
    });
  });

  test('the timeout option reaches the client', () async {
    final ai = Genkit(
      isDevEnv: false,
      plugins: [
        openAI(
          apiKey: 'test-key',
          httpClient: MockClient((_) => Completer<http.Response>().future),
        ),
      ],
    );
    addTearDown(ai.shutdown);
    final response = await ai.generate(
      model: openAI.responsesModel('gpt-5.4-nano'),
      prompt: 'hi',
      config: OpenAIResponsesOptions(timeout: 10),
    );
    expect(response, failedWith(StatusCode.deadlineExceeded));
  });
}
