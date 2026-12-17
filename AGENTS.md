# Genkit Dart Guide

## Structure

The repository is managed with [Melos](https://melos.invertase.dev/) (`melos.yaml`, with scripts in root `pubspec.yaml`):

- `packages/genkit`: Core framework (`lib/genkit.dart` entrypoint; `lib/src` split into `core`, `ai`).
- `packages/genkit_*`: First-party plugins (e.g., `genkit_google_genai`, `genkit_firebase_ai`, `genkit_shelf`).
- `packages/schemantic`: General-purpose Dart schema library (`@Schema()`).
- `packages/_schema_generator`: Generates `schemantic` schemas from Genkit JSON Schema types into `packages/genkit/lib/src/types.dart`.
- `testapps/`: Integration tests and sample apps.
- `tools/`: Helper scripts (e.g., `dart run tools/apply_license.dart` for license headers, `dart run tools/list_non_workspace_packages.dart` for non-workspace packages).

## Dart Version & Language Conventions

- Every package targets Dart 3.12 or later (`sdk: ^3.12.0`).
- Dot shorthands (Dart 3.10+, e.g., `this.backend = .any`, `firebaseAI().resolve(.model, ...)`, `outputSchema: .string()`, `return .response('ok')`), null-aware elements (`[?value]`), and digit separators are valid and used throughout the repo; do not replace them with fully qualified forms.

## Workspace Packages

Packages listed under `workspace:` in the root `pubspec.yaml` resolve from the repo root:

- **Resolve dependencies**: Run `dart pub get` from the repo root (or `melos bootstrap`). `pubspec.lock` is gitignored, so never edit it manually, pass `--enforce-lockfile`, or force-add it.
- **Analyze**: Run `dart analyze --fatal-infos <package>` from the repo root (or `melos run analyze` across the workspace).
- **Test**: Run `dart test` inside `<package>` (or `melos run test` across the workspace).
- **Format**: Run `dart format <files>` (or `dart format .`).

## Non-Workspace Packages

Packages excluded from the root `pubspec.yaml` `workspace:` list (enumerated by `dart run tools/list_non_workspace_packages.dart`) resolve independently inside their own directory:

- **Flutter packages** (`packages/genkit_firebase_ai`, `testapps/firebase_ai`, `testapps/flutter_genai`, `testapps/a2ui/client`): Inside the package directory, run `flutter --no-version-check pub get --no-example` and `flutter --no-version-check analyze`. Run `flutter --no-version-check test` in `packages/genkit_firebase_ai` and `testapps/a2ui/client` (matching `.github/workflows/flutter_ci.yml`; `testapps/firebase_ai` and `testapps/flutter_genai` run analyze only). In `testapps/firebase_ai`, run `./tool/stub_firebase_options.sh` before `analyze` if `lib/firebase_options.dart` is absent.
- **Dart web package** (`testapps/agents/web`): Inside `testapps/agents/web`, run `dart pub get` and `dart analyze --fatal-infos .`.

## Code Generation, Dependencies & Emulator Tests

- **Schema codegen**: When `@Schema()` classes change, regenerate `*.g.dart` with `dart run build_runner build --delete-conflicting-outputs` inside the touched package directory followed by `dart run tools/apply_license.dart` from the repo root, and include the updated `*.g.dart` files. (`melos run build-gen` runs `build_runner` and `apply_license.dart` across core workspace packages only; it does not cover non-workspace Flutter packages or all testapps.)
- **Dependencies**: Pull external dependencies from `pub.dev` only (do not add git or custom-hosted URL dependencies).
- **Firestore emulator tests**: `packages/genkit_google_cloud` Firestore emulator tests (`melos run test-firestore`) require Java and the Firebase CLI.

## Schemantic (`@Schema()`)

This repo uses `packages/schemantic` to define typed schemas with `@Schema()`; the abstract class name must start with `$` (see `packages/schemantic/README.md` for details). Built-in helpers cover basic types: `string`, `voidSchema`, `dynamicSchema`, `list`, `map`.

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

Run code generation inside the package directory, then reapply license headers from the repo root:

```bash
dart run build_runner build --delete-conflicting-outputs
dart run tools/apply_license.dart
```

This generates `MyObj` (regular constructor + `MyObj.fromJson(...)`) and `MyObj.$schema` (`SchemanticType<MyObj>`, with `MyObj.$schema.jsonSchema()`), which you pass to flows, actions, and tools:

```dart
ai.defineFlow(
  name: 'my-flow',
  inputSchema: MyObj.$schema,
  outputSchema: .string(),
  fn: (input, _) async {
    print(input.name);
    ...
  },
);
```

## Commit & PR Titles

- Use Conventional Commits; for package-specific changes, use the package name as scope (e.g., `fix(genkit): ...`, `fix(genkit_openai): ...`, `fix(genkit_firebase_ai): ...`).
- Keep headers `<= 100` characters (`commitlint.config.js` enforces `header-max-length: 100`).
