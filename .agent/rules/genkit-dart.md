---
trigger: always_on
---

See `AGENTS.md` at the repository root for repo structure, workspace vs. non-workspace Flutter/web commands, formatting, analysis, testing, and commit conventions.

# Schemantic

Using `schemantic` package (see `packages/schemantic`). Defines schemas using the `@Schema()` annotation; the abstract class name must start with `$`.

If ever encountering schemantic schemas (classes starting with `$` or `Blah.$schema`), check out `packages/schemantic/README.md`.

## Basic usage

```dart
import 'package:schemantic/schemantic.dart';

part 'my_file.g.dart';

@Schema()
abstract class $MyObj {
  String get name;
  $MySubObj get subObj;
}

@Schema()
abstract class $MySubObj {
  String get foo;
}
```

In addition to being able to generate object schemas from abstract classes, `schemantic` has convenient helpers for basic types: `string`, `voidSchema`, `dynamicSchema`, `list`, `map`.

## Generation

Run the generator:

```bash
dart run build_runner build --delete-conflicting-outputs
```

This generates `MyObj` (data class), which has `MyObj.$schema` (`SchemanticType<MyObj>`) schema definitions which can be used to get JSON Schema (`MyObj.$schema.jsonSchema()`, which returns the JSON Schema as a `Map<String, Object?>`). `MyObj` has a regular constructor (`MyObj(name: 'blah', subObj: MySubObj(foo: 'blah'))`) and a factory `MyObj.fromJson({..json.})`.

## Usage

Use the generated `$schema` when defining flows, actions, or tools, etc.:

```dart
ai.defineFlow(
  name: 'my-flow',
  inputSchema: MyObj.$schema,
  outputSchema: .string(),
  fn: (input, _) async {
    print(input.name); // Typed access
    ...
  }
);
```
