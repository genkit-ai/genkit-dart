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
import 'dart:io';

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

/// Records each request as the plugin sends it, and answers with `{}`.
class _SeenRequests extends http.BaseClient {
  final requests = <http.BaseRequest>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
  }
}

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
        apiKey: 'test-key',
        httpClient: MockClient((request) async => reply(sent++)),
        timeout: timeout,
      );
    }

    /// Runs [body], recording in [delays] the timers it waits on between
    /// attempts and ending them at once.
    Future<T> recordDelays<T>(Future<T> Function() body) => runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration < const Duration(seconds: 1) ||
              duration >= ResponsesClient.defaultTimeout) {
            return parent.createTimer(zone, duration, callback);
          }
          delays.add(duration);
          return parent.createTimer(zone, Duration.zero, callback);
        },
      ),
    );

    /// At least [delay], and at most a tenth over it.
    Matcher about(Duration delay) =>
        allOf(greaterThanOrEqualTo(delay), lessThanOrEqualTo(delay * 1.1));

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

    test('keeps an error body without a content type as UTF-8', () async {
      final body = jsonEncode(_error('Không được.'));
      await expectLater(
        client((_) => http.Response.bytes(utf8.encode(body), 400)).create({}),
        throwsA(
          isA<GenkitException>()
              .having((e) => e.message, 'message', contains('Không được.'))
              .having((e) => e.details, 'details', body),
        ),
      );
    });

    test('a redirect it cannot follow fails', () async {
      await expectLater(
        client((_) => http.Response('Moved.', 307)).create({}),
        throwsStatus(StatusCode.fromHttpStatus(307), contains('HTTP 307')),
      );
    });

    test('retries a rate limit, honouring Retry-After', () async {
      final responses = client(
        (attempt) => attempt < 2
            ? _reply(429, _error('Slow down.'), {'retry-after': '3'})
            : _reply(200, {'id': 'resp_1'}),
      );
      expect(await recordDelays(() => responses.create({})), {'id': 'resp_1'});
      expect(delays, hasLength(2));
      expect(delays, everyElement(about(const Duration(seconds: 3))));
    });

    test('backs off when Retry-After is not finite', () async {
      final responses = client(
        (attempt) => attempt < 1
            ? _reply(429, _error('Slow down.'), {'retry-after': 'Infinity'})
            : _reply(200, {'id': 'resp_1'}),
      );
      expect(await recordDelays(() => responses.create({})), {'id': 'resp_1'});
      expect(delays.single, about(const Duration(seconds: 1)));
    });

    test('backs off without Retry-After, then gives up', () async {
      final responses = client((_) => _reply(429, _error('Slow down.')));
      await expectLater(
        recordDelays(() => responses.create({})),
        throwsStatus(StatusCode.resourceExhausted),
      );
      expect(sent, 4);
      expect(delays, [
        for (final seconds in [1, 2, 4]) about(Duration(seconds: seconds)),
      ]);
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

    test('times out each attempt, not the waits between them', () async {
      final responses = client(
        (attempt) => attempt < 1
            ? _reply(429, _error('Slow down.'))
            : _reply(200, {'id': 'resp_1'}),
        timeout: const Duration(milliseconds: 500),
      );
      expect(await responses.create({}), {'id': 'resp_1'});
      expect(sent, 2);
    });
  });

  for (final (stalled, reply) in [
    ('reply', ''),
    ('reply body', 'HTTP/1.1 200 OK\r\ncontent-length: 99\r\n\r\n{'),
    ('error body', 'HTTP/1.1 500 Error\r\ncontent-length: 99\r\n\r\n{'),
  ]) {
    test('a timeout on a stalled $stalled closes the connection', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final closed = Completer<void>();
      server.listen((socket) {
        socket.write(reply);
        socket.listen((_) {}, onDone: closed.complete);
      });
      final httpClient = http.Client();
      addTearDown(httpClient.close);
      final client = ResponsesClient(
        apiKey: 'test-key',
        baseUrl: 'http://${server.address.address}:${server.port}/v1',
        httpClient: httpClient,
        timeout: const Duration(milliseconds: 200),
      );
      await expectLater(
        client.create({}),
        throwsA(
          isA<GenkitException>().having(
            (e) => e.status,
            'status',
            StatusCode.deadlineExceeded,
          ),
        ),
      );
      await closed.future;
    }, timeout: const Timeout(Duration(seconds: 10)));
  }

  test('a custom client can read the request body', () async {
    final seen = _SeenRequests();
    final client = ResponsesClient(apiKey: 'test-key', httpClient: seen);
    await client.create({'model': 'gpt-5.4-nano'});
    expect(
      seen.requests.single,
      isA<http.Request>().having(
        (r) => r.body,
        'body',
        '{"model":"gpt-5.4-nano"}',
      ),
    );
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
