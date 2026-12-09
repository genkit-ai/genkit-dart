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

import 'package:schemantic/schemantic.dart';
import 'package:test/test.dart';

void main() {
  group('flatten', () {
    test('inlines a \$ref and strips \$defs', () {
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/City',
        r'$defs': {
          'City': {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
            },
          },
        },
      };

      expect(schema.flatten(), {
        'type': 'object',
        'properties': {
          'name': {'type': 'string'},
        },
      });
    });

    test('a property named definitions is a property', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'term': {'type': 'string'},
          'definitions': {
            'type': 'array',
            'items': {'type': 'string'},
          },
        },
        'required': ['term', 'definitions'],
      };

      expect(schema.flatten(), schema);
    });

    test('keeps the keywords beside a \$ref', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'code': {
            r'$ref': r'#/$defs/Code',
            'maxLength': 3,
            'description': 'Three letters',
          },
        },
        r'$defs': {
          'Code': {'type': 'string', 'description': 'A code'},
        },
      };

      expect(schema.flatten(), {
        'type': 'object',
        'properties': {
          'code': {
            'type': 'string',
            'maxLength': 3,
            'description': 'Three letters',
          },
        },
      });
    });

    test('still refuses a recursive schema', () {
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/Node',
        r'$defs': {
          'Node': {
            'type': 'object',
            'properties': {
              'children': {
                'type': 'array',
                'items': {r'$ref': r'#/$defs/Node'},
              },
            },
          },
        },
      };

      expect(
        schema.flatten,
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith('Circular reference detected'),
          ),
        ),
      );
    });

    test('decodes escaped pointer segments', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'slash': {r'$ref': r'#/$defs/a~1b'},
          'tilde': {r'$ref': r'#/$defs/c~0d'},
          'percent': {r'$ref': r'#/$defs/e%20f'},
          // ~1 is decoded before ~0, so ~01 is a literal ~1, not a slash.
          'tildeOne': {r'$ref': r'#/$defs/g~01h'},
        },
        r'$defs': {
          'a/b': {'type': 'string'},
          'c~d': {'type': 'integer'},
          'e f': {'type': 'boolean'},
          'g~1h': {'type': 'number'},
        },
      };

      expect(schema.flatten(), {
        'type': 'object',
        'properties': {
          'slash': {'type': 'string'},
          'tilde': {'type': 'integer'},
          'percent': {'type': 'boolean'},
          'tildeOne': {'type': 'number'},
        },
      });
    });

    test('resolves a ref into the middle of a definition', () {
      // An unrelated definition with the ref's last segment as its name must
      // not be picked instead.
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'p': {r'$ref': r'#/$defs/Person/properties/name'},
        },
        r'$defs': {
          'Person': {
            'type': 'object',
            'properties': {
              'name': {'type': 'string'},
            },
          },
          'name': {'type': 'integer'},
        },
      };

      expect(schema.flatten(), {
        'type': 'object',
        'properties': {
          'p': {'type': 'string'},
        },
      });
    });

    test('resolves refs outside the definitions', () {
      // zod-to-json-schema points a reused schema at its first occurrence.
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'a': {
            'anyOf': [
              {'type': 'string'},
              {'type': 'null'},
            ],
          },
          'b': {r'$ref': '#/properties/a'},
          'c': {r'$ref': '#/properties/a/anyOf/0'},
        },
      };

      final properties = schema.flatten()['properties'] as Map;
      expect(properties['b'], properties['a']);
      expect(properties['c'], {'type': 'string'});
    });

    test(r'keeps $defs and definitions apart', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'x': {r'$ref': r'#/$defs/T'},
          'y': {r'$ref': '#/definitions/T'},
        },
        r'$defs': {
          'T': {'type': 'string'},
        },
        'definitions': {
          'T': {'type': 'integer'},
        },
      };

      expect(schema.flatten(), {
        'type': 'object',
        'properties': {
          'x': {'type': 'string'},
          'y': {'type': 'integer'},
        },
      });
    });

    test('leaves non-pointer refs alone', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'remote': {r'$ref': 'https://example.com/schemas/p.json'},
          'anchor': {r'$ref': '#node'},
        },
      };

      expect(schema.flatten(), schema);
    });

    test('refuses a ref that resolves to nothing', () {
      for (final ref in [
        r'#/$defs/Missing',
        r'#/$defs/T/properties',
        '#/properties/list/prefixItems/9',
        '#/properties/list/prefixItems/+0',
        '#/properties/list/prefixItems/00',
        '#/%zz',
        r'#/$defs/%FF',
      ]) {
        final schema = <String, Object?>{
          'type': 'object',
          'properties': {
            'list': {
              'type': 'array',
              'prefixItems': [
                {'type': 'string'},
              ],
            },
            'p': {r'$ref': ref},
          },
          r'$defs': {
            'T': {'type': 'string'},
          },
        };

        expect(
          schema.flatten,
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              'Reference not found: $ref',
            ),
          ),
          reason: ref,
        );
      }
    });

    test('leaves values under const, default, enum and examples alone', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'a': {
            'const': {r'$ref': '#/x'},
            'default': {r'$ref': '#'},
            'enum': [
              {r'$ref': r'#/$defs/T'},
            ],
            'examples': [
              {r'$ref': r'#/$defs/Missing'},
            ],
          },
          'b': {r'$ref': r'#/$defs/T'},
        },
        r'$defs': {
          'T': {'type': 'string'},
        },
      };

      final properties = schema.flatten()['properties'] as Map;
      expect(properties['a'], (schema['properties'] as Map)['a']);
      expect(properties['b'], {'type': 'string'});
    });

    test('refuses root recursion', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'next': {r'$ref': '#'},
        },
      };

      expect(
        schema.flatten,
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith('Circular reference detected'),
          ),
        ),
      );
    });
  });

  group('refStrategy', () {
    final node = <String, Object?>{
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
        'children': {
          'type': 'array',
          'items': {r'$ref': r'#/$defs/Node'},
        },
      },
    };

    test('flattens a schema without recursion', () {
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/Leaf',
        r'$defs': {
          'Leaf': {'type': 'object'},
        },
      };

      expect(schema.flatten(refStrategy: .bestEffort), {'type': 'object'});
    });

    test('promotes a recursive root definition and keeps the rest', () {
      final schema = <String, Object?>{
        r'$schema': 'http://json-schema.org/draft-07/schema#',
        r'$ref': r'#/$defs/Node',
        r'$defs': {'Node': node},
      };

      expect(schema.flatten(refStrategy: .bestEffort), {
        ...node,
        r'$schema': 'http://json-schema.org/draft-07/schema#',
        r'$defs': {'Node': node},
      });
    });

    test('leaves recursion below an object root as it is', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'root': {r'$ref': r'#/$defs/Node'},
        },
        r'$defs': {'Node': node},
      };

      expect(schema.flatten(refStrategy: .bestEffort), schema);
    });

    test('promotes a recursive non-object root definition', () {
      final nodes = <String, Object?>{
        'type': 'array',
        'items': {r'$ref': r'#/$defs/Nodes'},
      };
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/Nodes',
        r'$defs': {'Nodes': nodes},
      };

      expect(schema.flatten(refStrategy: .bestEffort), {
        ...nodes,
        r'$defs': {'Nodes': nodes},
      });
    });

    test('leaves a root that names another ref unpromoted', () {
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/Alias',
        r'$defs': {
          'Alias': {r'$ref': r'#/$defs/Node'},
          'Node': node,
        },
      };

      expect(schema.flatten(refStrategy: .bestEffort), schema);
    });

    test('leaves root recursion as it is', () {
      final schema = <String, Object?>{
        'type': 'object',
        'properties': {
          'next': {r'$ref': '#'},
        },
      };

      expect(schema.flatten(refStrategy: .bestEffort), schema);
    });

    test('keeps a ref that resolves to nothing and promotes the root', () {
      final leaf = <String, Object?>{
        'type': 'object',
        'properties': {
          'p': {r'$ref': r'#/$defs/Missing'},
        },
      };
      final schema = <String, Object?>{
        r'$ref': r'#/$defs/Leaf',
        r'$defs': {'Leaf': leaf},
      };

      expect(schema.flatten(refStrategy: .bestEffort), {
        ...leaf,
        r'$defs': {'Leaf': leaf},
      });
    });

    group('strict', () {
      test('is the default and throws on a cycle', () {
        final schema = <String, Object?>{
          r'$ref': r'#/$defs/Node',
          r'$defs': {'Node': node},
        };

        expect(
          () => schema.flatten(refStrategy: .strict),
          throwsA(isA<FormatException>()),
        );
        expect(schema.flatten, throwsA(isA<FormatException>()));
      });
    });

    group('keepRecursive', () {
      test('promotes a recursive root definition', () {
        final schema = <String, Object?>{
          r'$ref': r'#/$defs/Node',
          r'$defs': {'Node': node},
        };

        expect(schema.flatten(refStrategy: .keepRecursive), {
          ...node,
          r'$defs': {'Node': node},
        });
      });

      test('throws on a ref that does not resolve', () {
        final schema = <String, Object?>{
          r'$ref': r'#/$defs/Leaf',
          r'$defs': {
            'Leaf': {
              'type': 'object',
              'properties': {
                'p': {r'$ref': r'#/$defs/Missing'},
              },
            },
          },
        };

        expect(
          () => schema.flatten(refStrategy: .keepRecursive),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              startsWith('Reference not found'),
            ),
          ),
        );
      });

      test('throws on a ref that does not resolve after a cycle', () {
        final schema = <String, Object?>{
          'type': 'object',
          'properties': {
            'tree': {r'$ref': r'#/$defs/Node'},
            'p': {r'$ref': r'#/$defs/Missing'},
          },
          r'$defs': {'Node': node},
        };

        expect(
          () => schema.flatten(refStrategy: .keepRecursive),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              startsWith('Reference not found'),
            ),
          ),
        );
      });
    });
  });
}
