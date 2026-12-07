// Copyright 2025 Google LLC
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

extension SchemaFlatten on Map<String, Object?> {
  /// Flattens a JSON schema by dereferencing all `$ref`s and removing `$defs`.
  ///
  /// A local `$ref` that is a JSON Pointer (`#` or `#/...`) is resolved from
  /// the root of this schema, so it may point into `$defs`, `definitions`, or
  /// any other part of the schema. Other `$ref`s, such as anchors (`#name`)
  /// and refs to other documents, are left as they are, and so are values
  /// under `const`, `default`, `enum` and `examples`, which are data.
  ///
  /// Throws [FormatException] if the `$ref`s recurse, or if a local `$ref`
  /// does not resolve to a schema, whichever it reaches first.
  Map<String, Object?> flatten() => _flatten(this);
}

/// A workaround for model provider APIs, which want a tool or output schema
/// without `$ref`s and with an object at the root. Not for general use: see
/// [SchemaFlatten.flatten].
extension ProviderSchemaFlatten on Map<String, Object?> {
  /// [flatten], except that a schema it cannot flatten comes back as it is,
  /// with its `$ref`s and definitions kept: a recursive one, or one with a
  /// `$ref` that does not resolve.
  ///
  /// When such a schema's root is a `$ref` to an object definition, that
  /// definition is promoted to the root, since many APIs need `type: object`
  /// there. The `$ref`s left still resolve against the definitions that stay
  /// beside it.
  Map<String, Object?> flattenForProviders() {
    try {
      return flatten();
    } on FormatException {
      return _withRootDefPromoted(this);
    }
  }
}

/// Flattens a JSON schema by dereferencing all `$ref`s and removing `$defs`.
///
/// Throws [FormatException] if recursive references are detected.
Map<String, dynamic> _flatten(Map<String, dynamic> schema) {
  Map<String, dynamic> resolve(
    Map<String, dynamic> s,
    Set<String> visitedRefs,
  ) {
    if (s.containsKey('\$ref')) {
      final ref = s['\$ref'] as String;
      // Only a JSON Pointer can be resolved here; a ref to another document
      // or to an anchor (`#name`) is left as it is.
      if (!ref.startsWith('#') || (ref.length > 1 && ref[1] != '/')) return s;
      if (visitedRefs.contains(ref)) {
        throw FormatException('Circular reference detected: $ref');
      }

      final definition = _resolvePointer(schema, ref);
      final newVisited = Set<String>.from(visitedRefs)..add(ref);
      final resolved = resolve(definition, newVisited);

      // Keywords beside the `$ref` apply alongside the definition and win
      // where they overlap, so a `description` or `maxLength` on the
      // referencing site is not lost.
      final siblings = <String, dynamic>{
        for (final entry in s.entries)
          if (entry.key != '\$ref') entry.key: entry.value,
      };
      if (siblings.isEmpty) return resolved;
      return {...resolved, ...resolve(siblings, visitedRefs)};
    }

    // Deep copy and recursive traverse children
    final result = <String, dynamic>{};
    for (final entry in s.entries) {
      if (entry.key == '\$defs' || entry.key == 'definitions') {
        continue; // Strip definitions
      }

      final value = entry.value;
      if (_valueKeywords.contains(entry.key)) {
        // Data, which may look like a schema or a `$ref` without being one.
        result[entry.key] = value;
      } else if (_namedSubschemaKeywords.contains(entry.key) &&
          value is Map<String, dynamic>) {
        // The keys here are names chosen by the author, not keywords: a
        // property called `definitions` is a property, not a `$defs` block.
        result[entry.key] = <String, dynamic>{
          for (final named in value.entries)
            named.key: named.value is Map<String, dynamic>
                ? resolve(named.value as Map<String, dynamic>, visitedRefs)
                : named.value,
        };
      } else if (value is Map<String, dynamic>) {
        result[entry.key] = resolve(value, visitedRefs);
      } else if (value is List) {
        result[entry.key] = value.map((item) {
          if (item is Map<String, dynamic>) {
            return resolve(item, visitedRefs);
          }
          return item;
        }).toList();
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  return resolve(schema, {});
}

/// The schema the local [ref] points to in [root], read as a JSON Pointer
/// (RFC 6901) in a URI fragment.
///
/// Throws [FormatException] if it points to nothing, or to something other
/// than an object schema.
Map<String, dynamic> _resolvePointer(Map<String, dynamic> root, String ref) {
  Never notFound() => throw FormatException('Reference not found: $ref');

  final String pointer;
  try {
    pointer = Uri.decodeComponent(ref.substring(1));
    // `Uri.decodeComponent` reports a malformed `%` escape only as an
    // ArgumentError.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    notFound();
  } on FormatException {
    // An escape that is not valid UTF-8.
    notFound();
  }
  if (pointer.isNotEmpty && !pointer.startsWith('/')) notFound();

  Object? node = root;
  if (pointer.isNotEmpty) {
    for (final raw in pointer.substring(1).split('/')) {
      final token = raw.replaceAll('~1', '/').replaceAll('~0', '~');
      node = switch (node) {
        Map() when node.containsKey(token) => node[token],
        List() => switch (int.tryParse(token)) {
          // RFC 6901 allows no sign or leading zeros.
          final i? when i >= 0 && i < node.length && '$i' == token => node[i],
          _ => notFound(),
        },
        _ => notFound(),
      };
    }
  }
  if (node is! Map) notFound();
  return node.cast<String, dynamic>();
}

/// [schema] with its root `$ref` replaced by the definition it names, when
/// that definition is an object schema; [schema] unchanged otherwise.
///
/// Keywords beside the root `$ref`, among them the definitions, are kept and
/// win where they overlap.
Map<String, Object?> _withRootDefPromoted(Map<String, Object?> schema) {
  final ref = schema['\$ref'];
  if (ref is! String || !ref.startsWith('#')) return schema;

  final Map<String, dynamic> root;
  try {
    root = _resolvePointer(schema, ref);
  } on FormatException {
    return schema;
  }
  if (root.containsKey('\$ref') || root['type'] != 'object') return schema;

  return {
    ...root,
    for (final entry in schema.entries)
      if (entry.key != '\$ref') entry.key: entry.value,
  };
}

/// Keywords whose value is data rather than a schema.
const _valueKeywords = {'const', 'default', 'enum', 'examples'};

/// Keywords whose value is a map from author-chosen names to subschemas.
const _namedSubschemaKeywords = {
  'properties',
  'patternProperties',
  'dependentSchemas',
};
