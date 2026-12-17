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

import 'package:genkit/plugin.dart';
import 'package:http/http.dart' as http;
import 'package:openai_dart/openai_dart.dart' as sdk;

import 'responses_response.dart';

/// Raw JSON client for OpenAI's `POST /responses`.
///
/// Uses the SDK's lower-level methods for auth, sending and retries, not its
/// typed `responses.create`. That throws on a reply with no `created_at`,
/// `output` or item `id`, which some compatible hosts leave out. Raw JSON also
/// keeps the output items as the API sent them, which replay needs.
final class ResponsesClient {
  /// Creates a client for the API at `baseUrl`, or at OpenAI when null.
  ///
  /// `headers` go out with every request. Requests go through `httpClient`,
  /// which stays the caller's to close, or through a new client.
  ResponsesClient({
    required String apiKey,
    String? baseUrl,
    Map<String, String>? headers,
    http.Client? httpClient,
    this._timeout = defaultTimeout,
  }) : _client = sdk.OpenAIClient.withApiKey(
         apiKey,
         baseUrl: baseUrl,
         defaultHeaders: headers,
         httpClient: httpClient == null ? null : _RequestClient(httpClient),
       )..updateConfig(timeout: _timeout);

  /// How long a request may take when the caller sets no timeout.
  static const defaultTimeout = Duration(minutes: 10);

  final sdk.OpenAIClient _client;
  final Duration _timeout;

  /// Closes the HTTP client, unless the caller supplied it.
  void close() => _client.close();

  /// Sends [body] and returns the decoded response object.
  ///
  /// A rate-limited request is retried up to three times, honouring
  /// `Retry-After` up to two minutes. Other failures are not retried: a
  /// `POST /responses` is not idempotent. The timeout bounds each attempt.
  Future<Map<String, dynamic>> create(Map<String, dynamic> body) async {
    final responses = _client.responses;
    final request =
        http.Request('POST', responses.requestBuilder.buildUrl('/responses'))
          ..headers.addAll(responses.requestBuilder.buildHeaders())
          ..body = jsonEncode(body);
    final abort = Completer<void>();
    final http.Response response;
    try {
      response = await responses.interceptorChain.execute(
        request,
        abortTrigger: abort.future,
      );
    } on sdk.RequestTimeoutException {
      // The SDK's timeout leaves the connection open.
      abort.complete();
      throw _timeoutException();
    } on sdk.ApiException catch (e) {
      if (e.cause case final http.Response reply) {
        throw _apiException(reply.statusCode, _text(reply));
      }
      rethrow;
    }
    final text = _text(response);
    // The SDK throws only for 400 and above.
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _apiException(response.statusCode, text);
    }
    return _decodeObject(text);
  }

  /// Sends [body] with `stream: true` and yields each decoded server-sent
  /// event.
  ///
  /// Not retried. The timeout bounds the wait for the response to start.
  /// Throws for an error status and for an `error` event.
  Stream<Map<String, dynamic>> stream(Map<String, dynamic> body) async* {
    final responses = _client.responses;
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            'POST',
            responses.requestBuilder.buildUrl('/responses'),
            abortTrigger: abort.future,
          )
          ..headers.addAll(responses.requestBuilder.buildStreamingHeaders())
          ..body = jsonEncode({...body, 'stream': true});
    final response = await responses.httpClient
        .send(request)
        .timeout(
          _timeout,
          onTimeout: () {
            abort.complete();
            throw _timeoutException();
          },
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _apiException(
        response.statusCode,
        await response.stream.bytesToString(),
      );
    }

    final data = <String>[];
    Map<String, dynamic>? event() {
      if (data.isEmpty) return null;
      final payload = data.join('\n');
      data.clear();
      if (payload == '[DONE]') return null;
      final decoded = _decodeObject(payload);
      if (decoded['type'] == 'error') {
        final error = decoded['error'];
        final message = error is Map ? error['message'] : decoded['message'];
        final code = error is Map ? error['code'] : decoded['code'];
        throw GenkitException(
          'OpenAI API error: ${message ?? 'the stream failed'}',
          status: responsesFailureStatus(code),
          details: payload,
        );
      }
      return decoded;
    }

    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.isEmpty) {
        if (event() case final decoded?) yield decoded;
      } else if (line.startsWith('data:')) {
        final value = line.substring('data:'.length);
        data.add(value.startsWith(' ') ? value.substring(1) : value);
      }
    }
    if (event() case final decoded?) yield decoded;
  }

  /// The body of [response] as UTF-8, which `Response.body` assumes only when
  /// the content type says so.
  static String _text(http.Response response) =>
      utf8.decode(response.bodyBytes, allowMalformed: true);

  GenkitException _timeoutException() => GenkitException(
    'OpenAI API error: the request timed out after '
    '${_timeout.inMilliseconds} ms.',
    status: StatusCode.deadlineExceeded,
  );

  static Map<String, dynamic> _decodeObject(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      throw GenkitException(
        'OpenAI API error: the response is not JSON.',
        status: StatusCode.internal,
        details: body,
        cause: e,
      );
    }
    if (decoded is! Map) {
      throw GenkitException(
        'OpenAI API error: the response is not a JSON object.',
        status: StatusCode.internal,
        details: body,
      );
    }
    return decoded.cast<String, dynamic>();
  }

  static Map<String, dynamic>? _errorObject(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        return (decoded['error'] as Map).cast<String, dynamic>();
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static GenkitException _apiException(int statusCode, String body) {
    final message = _errorObject(body)?['message'];
    return GenkitException(
      'OpenAI API error: ${message is String ? message : 'HTTP $statusCode'}',
      status: StatusCode.fromHttpStatus(statusCode),
      details: body,
    );
  }
}

/// Sends every request to the wrapped client as an [http.Request].
///
/// Given an abort trigger, the SDK sends a private request type, which hides
/// the body from a caller's client that checks for [http.Request].
final class _RequestClient extends http.BaseClient {
  _RequestClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is http.Request) return _inner.send(request);
    final body = await request.finalize().toBytes();
    return _inner.send(
      http.AbortableRequest(
          request.method,
          request.url,
          abortTrigger: request is http.Abortable ? request.abortTrigger : null,
        )
        ..headers.addAll(request.headers)
        ..bodyBytes = body,
    );
  }
}
