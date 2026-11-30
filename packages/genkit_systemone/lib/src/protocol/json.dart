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

import 'dart:convert';

/// A JSON value kept as the text it was given, so it reaches the server
/// unchanged.
///
/// A state parsed with `stateJSON` is one: decoding it would turn an integer
/// past 2^53 into a rounded double on the web, so the text goes on the wire
/// verbatim. It is checked to be JSON when it is made.
final class RawJson {
  /// Wraps [text], which must be one JSON value.
  ///
  /// Throws a [FormatException] when it is not.
  RawJson(String text) : text = text.trim() {
    jsonDecode(this.text);
  }

  /// The JSON text, trimmed.
  final String text;

  /// The value the text holds, decoded.
  Object? get value => jsonDecode(text);

  @override
  String toString() => text;
}

/// Encodes [value] as JSON, with any [RawJson] in it written as its text.
///
/// A value that contains itself throws a [JsonCyclicError], as [jsonEncode]
/// does, rather than recursing until the stack runs out. A map key that is
/// not a String throws a [JsonUnsupportedObjectError] for that key.
String encodeJson(Object? value) {
  final out = StringBuffer();
  _write(out, value, Set.identity());
  return out.toString();
}

void _write(StringBuffer out, Object? value, Set<Object> open) {
  if (value is Map || value is Iterable) {
    if (!open.add(value!)) throw JsonCyclicError(value);
  }
  switch (value) {
    case RawJson(:final text):
      out.write(text);
    case Map():
      out.write('{');
      var first = true;
      for (final entry in value.entries) {
        // jsonEncode refuses a key that is not a String; so does this,
        // rather than writing its toString, which can repeat a key.
        final key = entry.key;
        if (key is! String) throw JsonUnsupportedObjectError(key);
        if (!first) out.write(',');
        first = false;
        out.write(jsonEncode(key));
        out.write(':');
        _write(out, entry.value, open);
      }
      out.write('}');
    case Iterable():
      out.write('[');
      var first = true;
      for (final item in value) {
        if (!first) out.write(',');
        first = false;
        _write(out, item, open);
      }
      out.write(']');
    default:
      // Scalars, and objects with a toJson, which jsonEncode calls.
      out.write(jsonEncode(value));
  }
  if (value is Map || value is Iterable) open.remove(value);
}
