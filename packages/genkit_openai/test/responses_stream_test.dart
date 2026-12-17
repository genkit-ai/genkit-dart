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
import 'package:genkit_openai/src/responses_response.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'responses_wire_client.dart';

/// An SSE body holding [events], one `event:`/`data:` frame each.
String _sse(List<Map<String, dynamic>> events) => [
  for (final event in events)
    'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n',
].join();

Map<String, dynamic> _completed(Map<String, dynamic> response) => {
  'type': 'response.completed',
  'response': response,
};

Map<String, dynamic> _textDelta(String delta) => {
  'type': 'response.output_text.delta',
  'output_index': 0,
  'content_index': 0,
  'delta': delta,
};

/// A client that answers every POST with [chunks] as an SSE stream, and
/// records each request body.
MockClient _sseClient(
  List<Map<String, dynamic>> bodies,
  List<String> chunks, {
  Map<String, dynamic> Function()? json,
}) => MockClient.streaming((request, bodyStream) async {
  final body = await utf8.decodeStream(bodyStream);
  bodies.add((jsonDecode(body) as Map).cast<String, dynamic>());
  if (json != null) {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(json()))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
  return http.StreamedResponse(
    Stream.fromIterable(chunks.map(utf8.encode)),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
});

void main() {
  late List<Map<String, dynamic>> bodies;
  late List<ModelResponseChunk> chunks;

  Future<GenerateResult<Object?>> stream(
    List<String> sse, {
    String model = 'gpt-5.4-nano',
    List<String>? toolNames,
    Map<String, dynamic> Function()? json,
    bool scalar = false,
    String? baseUrl,
  }) async {
    bodies = [];
    chunks = [];
    final ai = Genkit(
      isDevEnv: false,
      plugins: [
        openAI(
          apiKey: 'test-key',
          baseUrl: baseUrl,
          httpClient: _sseClient(bodies, sse, json: json),
        ),
      ],
    );
    addTearDown(ai.shutdown);
    ai.defineTool(
      name: 'get_weather',
      description: 'Get weather',
      fn: (input, ctx) async => .response({'temp': 20}),
    );
    final result = await ai.generate(
      model: openAI.responsesModel(model),
      prompt: 'hi',
      toolNames: toolNames,
      returnToolRequests: toolNames != null ? true : null,
      outputSchema: scalar ? .integer() : null,
      onChunk: (chunk) => chunks.add(chunk.modelChunk),
    );
    return result;
  }

  test(
    'a recorded stream gives chunks and the non-streaming message',
    () async {
      final sse = File(
        'test/fixtures/responses/stream_function_call.sse',
      ).readAsStringSync();
      final result = await stream([sse], toolNames: ['get_weather']);

      expect(bodies.single['stream'], isTrue);
      final parts = [for (final c in chunks) ...c.content];
      expect(parts.every((p) => p.isToolRequest), isTrue);
      expect(parts.first.toolRequest!.name, 'get_weather');
      expect(parts.first.toolRequest!.partial, isTrue);
      expect(parts.last.toolRequest!.input, {'city': 'Paris'});

      final terminal =
          sse
                  .split('\n')
                  .where((l) => l.startsWith('data: '))
                  .map(
                    (l) => jsonDecode(l.substring(6)) as Map<String, dynamic>,
                  )
                  .last['response']
              as Map<String, dynamic>;
      expect(
        result.message!.toJson(),
        fromResponsesResponse(
          terminal,
          unwrapRoot: false,
          stored: false,
        ).message!.toJson(),
      );
    },
  );

  test('text and reasoning summaries stream as they arrive', () async {
    final result = await stream([
      _sse([
        {
          'type': 'response.reasoning_summary_text.delta',
          'output_index': 0,
          'summary_index': 0,
          'delta': 'Thinking',
        },
        _textDelta('Hel'),
        _textDelta('lo'),
        _completed(responseJson(output: [messageItem('Hello')])),
      ]),
    ]);
    expect(
      [
        for (final c in chunks)
          for (final p in c.content)
            p.isReasoning ? 'r:${p.reasoning}' : p.text,
      ],
      ['r:Thinking', 'Hel', 'lo'],
    );
    expect(result.text, 'Hello');
  });

  test('a wrapped scalar streams unwrapped, however it is split', () async {
    final sse = _sse([
      for (final piece in ['{"va', 'lue"', ': 4', '2}']) _textDelta(piece),
      _completed(responseJson(output: [messageItem('{"value": 42}')])),
    ]);
    // Split the bytes at arbitrary points, mid-frame.
    final pieces = [
      for (var i = 0; i < sse.length; i += 7)
        sse.substring(i, i + 7 > sse.length ? sse.length : i + 7),
    ];
    final result = await stream(pieces, scalar: true);
    expect(chunks.map((c) => c.content.single.text).join(), '42');
    expect(result.output, 42);
  });

  test('a stream that ends early fails', () async {
    final result = await stream([
      _sse([_textDelta('Hel')]),
    ]);
    expect(result, failedWith(StatusCode.unavailable));
  });

  test('a stream that ends early sends no held-back text', () async {
    final result = await stream([
      _sse([_textDelta('{"va')]),
    ], scalar: true);
    expect(result, failedWith(StatusCode.unavailable));
    expect(chunks, isEmpty);
  });

  test('a terminal event without a response object fails', () async {
    final result = await stream([
      _sse([
        {'type': 'response.completed', 'response': 'oops'},
      ]),
    ]);
    expect(
      result,
      failedWith(StatusCode.internal, contains('response.completed')),
    );
  });

  test('a cancelled response ends the stream as aborted', () async {
    final result = await stream([
      _sse([
        _textDelta('Hel'),
        {
          'type': 'response.cancelled',
          'response': responseJson(status: 'cancelled', output: []),
        },
      ]),
    ]);
    expect(result.finishReason, FinishReason.aborted);
  });

  test('a failed response fails', () async {
    final result = await stream([
      _sse([
        {
          'type': 'response.failed',
          'response': responseJson(
            status: 'failed',
            output: [],
            error: {'code': 'server_error', 'message': 'Broke.'},
          ),
        },
      ]),
    ]);
    expect(result, failedWith(StatusCode.internal, contains('Broke.')));
  });

  for (final (event, matcher) in [
    (
      'incomplete',
      isA<GenerateResult<Object?>>()
          .having((r) => r.finishReason, 'finishReason', FinishReason.other)
          .having((r) => r.toolRequests, 'toolRequests', isEmpty),
    ),
    ('failed', failedWith(StatusCode.unknown, contains('no error given'))),
  ]) {
    test('a $event event whose response has no status is $event', () async {
      final result = await stream([
        _sse([
          {
            'type': 'response.$event',
            'response': responseJson(
              output: [
                {
                  'type': 'function_call',
                  'id': 'fc_1',
                  'call_id': 'call_1',
                  'name': 'get_weather',
                  'arguments': '',
                },
              ],
            )..remove('status'),
          },
        ]),
      ]);
      expect(result, matcher);
    });
  }

  test('a failed response sends no held-back text', () async {
    final result = await stream([
      _sse([
        _textDelta('{"va'),
        {
          'type': 'response.failed',
          'response': responseJson(
            status: 'failed',
            output: [],
            error: {'code': 'server_error', 'message': 'Broke.'},
          ),
        },
      ]),
    ], scalar: true);
    expect(result, failedWith(StatusCode.internal, contains('Broke.')));
    expect(chunks, isEmpty);
  });

  test('an error event with an unlisted code fails as UNKNOWN', () async {
    final result = await stream([
      _sse([
        {'type': 'error', 'code': 'x', 'message': 'Stream broke.'},
      ]),
    ]);
    expect(result, failedWith(StatusCode.unknown, contains('Stream broke.')));
  });

  test('an error event maps its code, top-level or nested', () async {
    for (final event in [
      {'type': 'error', 'code': 'rate_limit_exceeded', 'message': 'Slow.'},
      {
        'type': 'error',
        'error': {'code': 'rate_limit_exceeded', 'message': 'Slow.'},
      },
    ]) {
      final result = await stream([
        _sse([event]),
      ]);
      expect(
        result,
        failedWith(StatusCode.resourceExhausted, contains('Slow.')),
      );
    }
  });

  group('tool call arguments', () {
    final added = {
      'type': 'function_call',
      'id': 'fc_1',
      'call_id': 'call_1',
      'name': 'get_weather',
      'arguments': '',
      'status': 'in_progress',
    };
    final done = {
      ...added,
      'arguments': '{"city":"Paris"}',
      'status': 'completed',
    };

    List<Object?> streamedInputs() => [
      for (final c in chunks)
        for (final p in c.content)
          if (p.isToolRequest && p.toolRequest!.input != null)
            p.toolRequest!.input,
    ];

    test('sent only on output_item.done stream once', () async {
      await stream(
        [
          _sse([
            {
              'type': 'response.output_item.added',
              'output_index': 0,
              'item': added,
            },
            {
              'type': 'response.output_item.done',
              'output_index': 0,
              'item': done,
            },
            _completed(responseJson(output: [done])),
          ]),
        ],
        toolNames: ['get_weather'],
      );
      expect(streamedInputs(), [
        {'city': 'Paris'},
      ]);
    });

    test('sent by arguments.done are not sent again', () async {
      await stream(
        [
          _sse([
            {
              'type': 'response.output_item.added',
              'output_index': 0,
              'item': added,
            },
            {
              'type': 'response.function_call_arguments.done',
              'output_index': 0,
              'item_id': 'fc_1',
              'arguments': '{"city":"Paris"}',
            },
            {
              'type': 'response.output_item.done',
              'output_index': 0,
              'item': done,
            },
            _completed(responseJson(output: [done])),
          ]),
        ],
        toolNames: ['get_weather'],
      );
      expect(streamedInputs(), [
        {'city': 'Paris'},
      ]);
    });

    test(
      'cut off by the token cap finish with length, as non-streaming',
      () async {
        final sse = File(
          'test/fixtures/responses/stream_truncated_function_call.sse',
        ).readAsStringSync();
        final result = await stream([sse], toolNames: ['get_weather']);

        expect(result.error, isNull);
        expect(result.finishReason, FinishReason.length);
        expect(result.toolRequests, isEmpty);
        expect(streamedInputs(), isEmpty);
      },
    );

    test('that are not JSON are not a tool request', () async {
      final result = await stream(
        [
          _sse([
            {
              'type': 'response.output_item.added',
              'output_index': 0,
              'item': added,
            },
            {
              'type': 'response.function_call_arguments.done',
              'output_index': 0,
              'item_id': 'fc_1',
              'arguments': '{"city":',
            },
            {
              'type': 'response.output_item.done',
              'output_index': 0,
              'item': {...done, 'arguments': '{"city":'},
            },
            _completed(
              responseJson(
                output: [
                  {...done, 'arguments': '{"city":'},
                ],
              ),
            ),
          ]),
        ],
        toolNames: ['get_weather'],
      );
      expect(result.error, isNull);
      expect(result.toolRequests, isEmpty);
      expect(result.message!.content.single.custom, {
        'openai': {'type': 'function_call'},
      });
      expect(streamedInputs(), isEmpty);
    });
  });

  test('a generated image streams as a media chunk', () async {
    final image = {
      'id': 'ig_1',
      'type': 'image_generation_call',
      'status': 'completed',
      'output_format': 'png',
      'result': '/9j/4AAQSkZJRgABAQ==',
    };
    await stream([
      _sse([
        {'type': 'response.output_item.done', 'output_index': 0, 'item': image},
        _completed(responseJson(output: [image])),
      ]),
    ]);
    final media = [
      for (final c in chunks) ...c.content,
    ].where((p) => p.isMedia).single.media!;
    expect(media.contentType, 'image/jpeg');
    expect(media.url, 'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQ==');
  });

  test('a model that does not stream answers in one chunk', () async {
    final result = await stream(const [], model: 'o3-pro', json: responseJson);
    expect(bodies.single, isNot(contains('stream')));
    expect(chunks, hasLength(1));
    expect(result.text, 'ok');
  });

  test('on OpenAI\'s regional host, the model answers in one chunk', () async {
    await stream(
      const [],
      model: 'o3-pro',
      json: responseJson,
      baseUrl: 'https://eu.api.openai.com/v1',
    );
    expect(bodies.single, isNot(contains('stream')));
    expect(chunks, hasLength(1));
  });

  test('behind a custom host, the same model streams', () async {
    final result = await stream(
      [
        _sse([_textDelta('ok'), _completed(responseJson())]),
      ],
      model: 'o3-pro',
      baseUrl: 'https://proxy.example.com/v1',
    );
    expect(bodies.single['stream'], isTrue);
    expect(result.text, 'ok');
  });

  group('over a socket, a terminal event ends the call', () {
    late HttpServer server;
    late http.Client httpClient;
    late Genkit ai;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      httpClient = http.Client();
      addTearDown(httpClient.close);
      ai = Genkit(
        isDevEnv: false,
        plugins: [
          openAI(
            apiKey: 'test-key',
            baseUrl: 'http://${server.address.address}:${server.port}/v1',
            httpClient: httpClient,
          ),
        ],
      );
      addTearDown(ai.shutdown);
    });

    /// Answers the next POST with [events] in one chunk of a chunked body
    /// that never ends, and returns its socket.
    Future<Socket> answer(List<Map<String, dynamic>> events) async {
      final request = await server.firstWhere((r) => r.method == 'POST');
      await request.drain<void>();
      request.response.headers
        ..contentType = ContentType('text', 'event-stream')
        ..chunkedTransferEncoding = true;
      final socket = await request.response.detachSocket();
      final body = utf8.encode(_sse(events));
      socket
        ..write('${body.length.toRadixString(16)}\r\n')
        ..add(body)
        ..write('\r\n');
      await socket.flush();
      return socket;
    }

    Future<GenerateResult<Object?>> generate() => ai.generate(
      model: openAI.responsesModel('gpt-5.4-nano'),
      prompt: 'hi',
      onChunk: (_) {},
    );

    final terminals = {
      'response.completed': (
        responseJson(output: [messageItem('Paris')]),
        isA<GenerateResult<Object?>>().having((r) => r.text, 'text', 'Paris'),
      ),
      'response.incomplete': (
        responseJson(
          status: 'incomplete',
          incompleteDetails: {'reason': 'max_output_tokens'},
        ),
        isA<GenerateResult<Object?>>().having(
          (r) => r.finishReason,
          'finishReason',
          FinishReason.length,
        ),
      ),
      'response.failed': (
        responseJson(
          status: 'failed',
          output: [],
          error: {'code': 'server_error', 'message': 'Broke.'},
        ),
        failedWith(StatusCode.internal, contains('Broke.')),
      ),
      'response.cancelled': (
        responseJson(status: 'cancelled', output: []),
        isA<GenerateResult<Object?>>().having(
          (r) => r.finishReason,
          'finishReason',
          FinishReason.aborted,
        ),
      ),
    };

    for (final MapEntry(key: type, value: (response, matcher))
        in terminals.entries) {
      test('$type, when the connection stays open', () async {
        final result = generate();
        final socket = await answer([
          {'type': type, 'response': response},
        ]);
        addTearDown(socket.destroy);
        expect(await result, matcher);
        // Ends only when the client closes its side.
        await socket.drain<void>().catchError((Object _) {});
      }, timeout: const Timeout(Duration(seconds: 10)));

      test('$type, when the connection breaks', () async {
        final result = generate();
        final socket = await answer([
          {'type': type, 'response': response},
        ]);
        socket.destroy();
        expect(await result, matcher);
      });
    }

    test('a connection that breaks before one fails the call', () async {
      final result = generate();
      final socket = await answer([_textDelta('Par')]);
      socket.destroy();
      expect(
        await result,
        failedWith(StatusCode.internal, contains('Connection closed')),
      );
    });
  });

  group('the stream timeout', () {
    /// A client with a short timeout, and the end of its connection to a
    /// server that answers with [pieces], half a second apart, then waits.
    Future<(ResponsesClient, Future<void>)> connect(List<String> pieces) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final closed = Completer<void>();
      server.listen((socket) async {
        socket.listen((_) {}, onDone: closed.complete);
        for (final (i, piece) in pieces.indexed) {
          if (i > 0) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
          socket.write(piece);
        }
      });
      final httpClient = http.Client();
      addTearDown(httpClient.close);
      final client = ResponsesClient(
        apiKey: 'test-key',
        baseUrl: 'http://${server.address.address}:${server.port}/v1',
        httpClient: httpClient,
        timeout: const Duration(milliseconds: 250),
      );
      return (client, closed.future);
    }

    for (final (stalled, pieces) in [
      ('response', <String>[]),
      ('error body', ['HTTP/1.1 500 Error\r\ncontent-length: 99\r\n\r\n{']),
    ]) {
      test('ends a stalled $stalled and closes the connection', () async {
        final (client, closed) = await connect(pieces);
        await expectLater(
          client.stream({}).toList(),
          throwsA(
            isA<GenkitException>().having(
              (e) => e.status,
              'status',
              StatusCode.deadlineExceeded,
            ),
          ),
        );
        await closed;
      }, timeout: const Timeout(Duration(seconds: 10)));
    }

    test('does not end a stream that has started', () async {
      final (client, _) = await connect([
        'HTTP/1.1 200 OK\r\nconnection: close\r\n\r\n',
        'data: {"type":"a"}\n\n',
        'data: {"type":"b"}\n\ndata: [DONE]\n\n',
      ]);
      expect(await client.stream({}).toList(), [
        {'type': 'a'},
        {'type': 'b'},
      ]);
    });
  });

  group('SSE decoding', () {
    Future<List<Map<String, dynamic>>> events(List<String> chunks) {
      final client = ResponsesClient(
        apiKey: 'test-key',
        httpClient: _sseClient([], chunks),
      );
      return client.stream({}).toList();
    }

    test('joins multi-line data and reads CRLF', () async {
      expect(
        await events([
          'data: {"type":\r\ndata: "a"}\r\n\r\n',
          'data: [DONE]\n\n',
        ]),
        [
          {'type': 'a'},
        ],
      );
    });

    test('decodes UTF-8 split across chunks', () async {
      final bytes = utf8.encode('data: {"type":"é"}\n\n');
      final client = ResponsesClient(
        apiKey: 'test-key',
        httpClient: MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.fromIterable([bytes.sublist(0, 16), bytes.sublist(16)]),
            200,
          ),
        ),
      );
      expect(await client.stream({}).toList(), [
        {'type': 'é'},
      ]);
    });

    test('an event that is not JSON fails', () async {
      await expectLater(
        events(['data: {"type":"a"}\n\ndata: oops\n\n']),
        throwsA(
          isA<GenkitException>()
              .having((e) => e.status, 'status', StatusCode.internal)
              .having((e) => e.details, 'details', 'oops'),
        ),
      );
    });

    test('an error status fails before any event', () async {
      final client = ResponsesClient(
        apiKey: 'test-key',
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'message': 'Nope.'},
            }),
            400,
          ),
        ),
      );
      expect(
        client.stream({}).toList(),
        throwsA(
          isA<GenkitException>()
              .having((e) => e.status, 'status', StatusCode.invalidArgument)
              .having((e) => e.message, 'message', contains('Nope.')),
        ),
      );
    });

    test('asks for an event stream', () async {
      late http.BaseRequest seen;
      final client = ResponsesClient(
        apiKey: 'test-key',
        httpClient: MockClient((request) async {
          seen = request;
          return http.Response('', 200);
        }),
      );
      await client.stream({}).toList();
      expect(seen.headers['Accept'], 'text/event-stream');
    });
  });
}
