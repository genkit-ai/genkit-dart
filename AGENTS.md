# Genkit Dart Guide

See `.agent/rules/genkit-dart.md` for repository structure, Melos scripts, and `schemantic` (`@Schema()`) usage, and `.gemini/styleguide.md` for Dart 3.12+ language conventions.

## Workspace Packages

Packages listed under `workspace:` in the root `pubspec.yaml` resolve from the repo root:

- **Resolve dependencies**: Run `dart pub get` from the repo root. `pubspec.lock` is gitignored, so never pass `--enforce-lockfile` or force-add `pubspec.lock`.
- **Analyze**: Run `dart analyze --fatal-infos <package>` from the repo root (or `melos run analyze` across the workspace).
- **Test**: Run `dart test` inside `<package>` (or `melos run test` across the workspace).
- **Format**: Run `dart format <files>` (or `dart format .`).

## Non-Workspace Packages

Packages excluded from the root `pubspec.yaml` `workspace:` list resolve independently inside their own directory:

- **Flutter packages** (`packages/genkit_firebase_ai`, `testapps/firebase_ai`, `testapps/flutter_genai`, `testapps/a2ui/client`): Inside the package directory, run `flutter --no-version-check pub get --no-example`, `flutter --no-version-check analyze`, and `flutter --no-version-check test`. In `testapps/firebase_ai`, run `./tool/stub_firebase_options.sh` before `analyze` if `lib/firebase_options.dart` is absent.
- **Dart web package** (`testapps/agents/web`): Inside `testapps/agents/web`, run `dart pub get` and `dart analyze --fatal-infos .`.

## Code Generation, Dependencies & Emulator Tests

- **Schema codegen**: When `@Schema()` classes change, regenerate `*.g.dart` with `dart run build_runner build --delete-conflicting-outputs` inside the touched package directory (or `melos run build-gen` for multi-package changes) and include the updated `*.g.dart` files.
- **Dependencies**: Pull external dependencies from `pub.dev` only (do not add git or custom-hosted URL dependencies).
- **Firestore emulator tests**: `packages/genkit_google_cloud` Firestore emulator tests (`melos run test-firestore`) require Java and the Firebase CLI.

## Commit & PR Titles

- Use Conventional Commits with the package name as scope (e.g., `fix(genkit): ...`, `fix(genkit_openai): ...`, `fix(genkit_firebase_ai): ...`).
- Keep headers `<= 100` characters (`commitlint.config.js` enforces `header-max-length: 100`).
