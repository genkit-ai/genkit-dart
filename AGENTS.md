# Genkit Dart Guide

See `.agent/rules/genkit-dart.md` for `schemantic` (`@Schema()`) usage and `.gemini/styleguide.md` for Dart 3.12+ language conventions.

## Structure

The repository is managed with [Melos](https://melos.invertase.dev/) (`melos.yaml`):

- `packages/genkit`: Core framework (`lib/genkit.dart` entrypoint; `lib/src` split into `core`, `ai`).
- `packages/genkit_*`: First-party plugins (e.g., `genkit_google_genai`, `genkit_firebase_ai`, `genkit_shelf`).
- `packages/schemantic`: General-purpose Dart schema library (`@Schema()`).
- `packages/_schema_generator`: Generates `schemantic` schemas from Genkit JSON Schema types into `packages/genkit/lib/src/types.dart`.
- `testapps/`: Integration tests and sample apps.
- `tools/`: Helper scripts (e.g., `dart run tools/apply_license.dart` for license headers).

## Workspace Packages

Packages listed under `workspace:` in the root `pubspec.yaml` resolve from the repo root:

- **Resolve dependencies**: Run `dart pub get` from the repo root (or `melos bootstrap`). `pubspec.lock` is gitignored, so never edit it manually, pass `--enforce-lockfile`, or force-add it.
- **Analyze**: Run `dart analyze --fatal-infos <package>` from the repo root (or `melos run analyze` across the workspace).
- **Test**: Run `dart test` inside `<package>` (or `melos run test` across the workspace).
- **Format**: Run `dart format <files>` (or `dart format .`).

## Non-Workspace Packages

Packages excluded from the root `pubspec.yaml` `workspace:` list resolve independently inside their own directory:

- **Flutter packages** (`packages/genkit_firebase_ai`, `testapps/firebase_ai`, `testapps/flutter_genai`, `testapps/a2ui/client`): Inside the package directory, run `flutter --no-version-check pub get --no-example`, `flutter --no-version-check analyze`, and (for packages with a `test/` directory) `flutter --no-version-check test`. In `testapps/firebase_ai`, run `./tool/stub_firebase_options.sh` before `analyze` and `test` if `lib/firebase_options.dart` is absent.
- **Dart web package** (`testapps/agents/web`): Inside `testapps/agents/web`, run `dart pub get` and `dart analyze --fatal-infos .`.

## Code Generation, Dependencies & Emulator Tests

- **Schema codegen**: When `@Schema()` classes change, regenerate `*.g.dart` with `dart run build_runner build --delete-conflicting-outputs` inside the touched package directory followed by `dart run tools/apply_license.dart` from the repo root (or run `melos run build-gen`, which reapplies license headers automatically), and include the updated `*.g.dart` files.
- **Dependencies**: Pull external dependencies from `pub.dev` only (do not add git or custom-hosted URL dependencies).
- **Firestore emulator tests**: `packages/genkit_google_cloud` Firestore emulator tests (`melos run test-firestore`) require Java and the Firebase CLI.

## Commit & PR Titles

- Use Conventional Commits with the package name as scope (e.g., `fix(genkit): ...`, `fix(genkit_openai): ...`, `fix(genkit_firebase_ai): ...`).
- Keep headers `<= 100` characters (`commitlint.config.js` enforces `header-max-length: 100`).
