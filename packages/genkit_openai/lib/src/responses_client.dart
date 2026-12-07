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
import 'dart:math';

import 'package:genkit/plugin.dart';
import 'package:http/http.dart' as http;

import 'responses_response.dart';

/// Raw JSON client for OpenAI's `POST /responses`.
///
/// Raw rather than `openai_dart`'s typed client: its response models reject
/// output item types they do not know and drop fields they do not declare,
/// and replaying a response needs every item and field exactly as sent.
final class ResponsesClient {
  /// Creates a client that posts to `endpoint` through `httpClient`.
  ///
  /// `delay` waits between retries; tests replace it.
  ResponsesClient({
    required this._httpClient,
    required this._endpoint,
    required this._headers,
    this._timeout = defaultTimeout,
    this._delay = _wait,
    Random? random,
  }) : _random = random ?? Random();

  /// How long a request may take when the caller sets no timeout.
  static const defaultTimeout = Duration(minutes: 10);

  /// Retries of a rate-limited request before its error is returned.
  static const maxRetries = 3;

  static const _initialDelay = Duration(seconds: 1);
  static const _maxDelay = Duration(seconds: 60);

  /// Error codes that mean the account is out of quota, which waiting does
  /// not fix.
  static const _permanentQuotaCodes = {
    'credit_balance_exhausted',
    'organization_spend_limit_exceeded',
    'project_spend_limit_exceeded',
    'organization_usage_limit_exceeded',
    'insufficient_quota',
  };

  final http.Client _httpClient;
  final Uri _endpoint;
  final Map<String, String> _headers;
  final Duration _timeout;
  final Future<void> Function(Duration) _delay;
  final Random _random;

  /// Sends [body] and returns the decoded response object.
  ///
  /// A rate-limited request is retried up to [maxRetries] times, honouring
  /// `Retry-After` up to two minutes. Other failures are not retried: a
  /// `POST /responses` is not idempotent. The timeout bounds each attempt.
  Future<Map<String, dynamic>> create(Map<String, dynamic> body) async {
    final encoded = jsonEncode(body);
    var backoff = _initialDelay;
    for (var attempt = 0; ; attempt++) {
      final abort = Completer<void>();
      final response =
          await Future(
            () async => http.Response.fromStream(
              await _send(encoded, stream: false, abort: abort),
            ),
          ).timeout(
            _timeout,
            onTimeout: () {
              abort.complete();
              throw _timeoutException();
            },
          );
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return _decodeObject(body);
      }
      final wait = attempt < maxRetries
          ? _retryDelay(response, body, backoff)
          : null;
      if (wait == null) throw _apiException(response.statusCode, body);
      await _delay(wait);
      backoff = backoff * 2 > _maxDelay ? _maxDelay : backoff * 2;
    }
  }

  /// Sends [body] with `stream: true` and yields each decoded server-sent
  /// event.
  ///
  /// Not retried. The timeout bounds the wait for the response to start.
  /// Throws for an error status and for an `error` event.
  Stream<Map<String, dynamic>> stream(Map<String, dynamic> body) async* {
    final abort = Completer<void>();
    final response =
        await _send(
          jsonEncode({...body, 'stream': true}),
          stream: true,
          abort: abort,
        ).timeout(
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

  Future<http.StreamedResponse> _send(
    String body, {
    required bool stream,
    required Completer<void> abort,
  }) {
    final request = http.AbortableRequest(
      'POST',
      _endpoint,
      abortTrigger: abort.future,
    );
    request.headers.addAll({
      ..._headers,
      'Content-Type': 'application/json',
      if (stream) 'Accept': 'text/event-stream',
    });
    request.body = body;
    return _httpClient.send(request);
  }

  GenkitException _timeoutException() => GenkitException(
    'OpenAI API error: the request timed out after '
    '${_timeout.inMilliseconds} ms.',
    status: StatusCode.deadlineExceeded,
  );

  /// How long to wait before retrying [response], whose body is [body], or
  /// null when it is not retried.
  Duration? _retryDelay(http.Response response, String body, Duration backoff) {
    if (response.statusCode != 429 || _isPermanentQuotaError(body)) {
      return null;
    }
    final hint = _retryAfter(response.headers);
    if (hint != null) {
      if (hint > _maxDelay * 2) return null;
      return hint < _initialDelay ? _initialDelay : hint;
    }
    final jitter = backoff.inMicroseconds * 0.1 * _random.nextDouble();
    return backoff + Duration(microseconds: jitter.round());
  }

  static bool _isPermanentQuotaError(String body) {
    final error = _errorObject(body);
    if (error == null) return false;
    return _permanentQuotaCodes.contains(error['code']) ||
        error['type'] == 'insufficient_quota';
  }

  /// The delay a `retry-after-ms` or `retry-after` header asks for, in that
  /// order, or null when neither holds a number.
  static Duration? _retryAfter(Map<String, String> headers) {
    final ms = double.tryParse(headers['retry-after-ms'] ?? '');
    if (ms != null && ms.isFinite && ms >= 0) {
      return Duration(microseconds: (ms * 1000).round());
    }
    final seconds = double.tryParse(headers['retry-after'] ?? '');
    if (seconds != null && seconds.isFinite && seconds >= 0) {
      return Duration(microseconds: (seconds * 1000000).round());
    }
    return null;
  }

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

Future<void> _wait(Duration duration) => Future<void>.delayed(duration);
