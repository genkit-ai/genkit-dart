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

import 'dart:io';

import 'package:args/args.dart';
import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';

enum BumpType {
  none,
  patch,
  minor,
  major;

  bool operator >(BumpType other) => index > other.index;
  bool operator <(BumpType other) => index < other.index;
  bool operator >=(BumpType other) => index >= other.index;
  bool operator <=(BumpType other) => index <= other.index;
}

class ConventionalCommit {
  final String type;
  final bool isBreaking;
  final String message;
  final String? scope;

  ConventionalCommit({
    required this.type,
    required this.isBreaking,
    required this.message,
    this.scope,
  });

  factory ConventionalCommit.parse(String message) {
    // Basic regex for conventional commits
    // e.g., "feat(scope)!: message"
    final regex = RegExp(r'^(\w+)(?:\((.*?)\))?(!?):\s*(.*)');
    final match = regex.firstMatch(message);

    if (match != null) {
      final type = match.group(1)!;
      final scope = match.group(2);
      final isBreaking =
          match.group(3) == '!' || message.contains('BREAKING CHANGE');
      final desc = match.group(4)!;
      return ConventionalCommit(
        type: type,
        isBreaking: isBreaking,
        message: desc,
        scope: scope,
      );
    }

    // Fallback if not matching exactly but contains BREAKING CHANGE
    return ConventionalCommit(
      type: 'chore', // default fallback
      isBreaking: message.contains('BREAKING CHANGE'),
      message: message,
    );
  }

  BumpType get bumpType {
    if (isBreaking) return BumpType.major;
    if (type == 'feat') return BumpType.minor;
    if (type == 'fix' || type == 'perf' || type == 'refactor') {
      return BumpType.patch;
    }
    return BumpType.none;
  }
}

class Package {
  final String name;
  final String path;
  final Version version;
  final bool publishToNone;
  final Map<String, String> dependencies;
  final Map<String, String> devDependencies;
  final String pubspecContent;

  Package({
    required this.name,
    required this.path,
    required this.version,
    required this.publishToNone,
    required this.dependencies,
    required this.devDependencies,
    required this.pubspecContent,
  });

  bool dependsOn(String packageName) {
    return dependencies.containsKey(packageName) ||
        devDependencies.containsKey(packageName);
  }
}

class Workspace {
  final Map<String, Package> packages;

  /// Minimum versions from the `floors:` section of packages.yaml. A package
  /// whose base version is below its floor is bumped to it (see
  /// [VersionPlanner.planBumps]).
  final Map<String, Version> floors;

  Workspace(this.packages, {this.floors = const {}}) {
    // Fail fast on config mistakes; a typo would otherwise silently leave a
    // package out of a major release.
    for (final MapEntry(key: name, value: floor) in floors.entries) {
      final pkg = packages[name];
      if (pkg == null) {
        throw FormatException('floors: unknown package "$name".');
      }
      if (pkg.publishToNone) {
        throw FormatException('floors: "$name" is not a publishable package.');
      }
      if (floor.isPreRelease) {
        throw FormatException(
          'floors: the floor for "$name" must be a stable version, got $floor.',
        );
      }
    }
  }

  static Future<Workspace> load(String packagesYamlPath) async {
    final file = File(packagesYamlPath);
    if (!await file.exists()) {
      throw Exception('Could not find $packagesYamlPath');
    }

    final content = await file.readAsString();
    final yaml = loadYaml(content) as YamlMap;
    final packageGlobs = yaml['packages'] as YamlList;

    final loadedPackages = <String, Package>{};
    final rootDir = file.parent.path;

    for (final globStr in packageGlobs) {
      final glob = Glob(p.join(rootDir, globStr.toString()));
      await for (final entity in glob.list(followLinks: false)) {
        if (entity is Directory) {
          final segments = p.split(entity.path);
          if (segments.contains('build') ||
              segments.contains('.dart_tool') ||
              segments.contains('.symlinks')) {
            continue;
          }
          final pubspecFile = File(p.join(entity.path, 'pubspec.yaml'));
          if (await pubspecFile.exists()) {
            final pubspecContent = await pubspecFile.readAsString();
            final pubspec = loadYaml(pubspecContent) as YamlMap;
            final name = pubspec['name'] as String;
            final versionStr = pubspec['version'] as String?;

            final deps = _parseDeps(pubspec['dependencies']);
            final devDeps = _parseDeps(pubspec['dev_dependencies']);
            final publishToNone =
                pubspec['publish_to'] == 'none' || versionStr == null;

            loadedPackages[name] = Package(
              name: name,
              path: entity.path,
              version: Version.parse(versionStr ?? '0.0.0'),
              publishToNone: publishToNone,
              dependencies: deps,
              devDependencies: devDeps,
              pubspecContent: pubspecContent,
            );
          }
        }
      }
    }

    // A bare `floors:` (all floors reached and deleted) parses as null.
    final floorsYaml = yaml['floors'];
    if (floorsYaml != null && floorsYaml is! YamlMap) {
      throw FormatException(
        'floors: must be a map of package name to version, got $floorsYaml.',
      );
    }
    final floors = <String, Version>{
      if (floorsYaml is YamlMap)
        for (final MapEntry(:key, :value) in floorsYaml.entries)
          key.toString(): Version.parse(value.toString()),
    };

    return Workspace(loadedPackages, floors: floors);
  }

  static Map<String, String> _parseDeps(dynamic yamlDeps) {
    if (yamlDeps is YamlMap) {
      return yamlDeps.map((key, value) {
        if (value is YamlMap) {
          // It might be a path dependency or something else.
          return MapEntry(key.toString(), value.toString());
        }
        return MapEntry(key.toString(), value?.toString() ?? 'any');
      });
    }
    return {};
  }
}

class GitService {
  Future<bool> tagExists(String tagName) async {
    final result = await Process.run('git', ['tag', '-l', tagName]);
    return result.exitCode == 0 && result.stdout.toString().trim() == tagName;
  }

  Future<String?> getLatestTag(String packageName) async {
    final result = await Process.run('git', [
      'describe',
      '--tags',
      '--match',
      '$packageName-v*',
      '--abbrev=0',
    ]);
    if (result.exitCode == 0) {
      return result.stdout.toString().trim();
    }
    return null;
  }

  /// Returns the highest *stable* (non-pre-release) tag for [packageName], or
  /// null if the package has never had a stable release. Used by `--graduate`
  /// to aggregate the whole rc cycle's commits into the stable changelog entry,
  /// rather than only the (empty) window since the latest rc tag.
  Future<String?> getLatestStableTag(String packageName) async {
    final prefix = '$packageName-v';
    final result = await Process.run('git', ['tag', '-l', '$prefix*']);
    if (result.exitCode != 0) return null;

    final tags = result.stdout
        .toString()
        .split('\n')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty);

    Version? best;
    String? bestTag;
    for (final tag in tags) {
      final versionStr = tag.substring(prefix.length);
      final Version version;
      try {
        version = Version.parse(versionStr);
      } on FormatException {
        // Skip malformed tags (e.g. leftovers from botched runs like
        // `pkg-v0.16.0---dry-run.1`).
        continue;
      }
      if (version.isPreRelease) continue;
      if (best == null || version > best) {
        best = version;
        bestTag = tag;
      }
    }
    return bestTag;
  }

  Future<List<String>> getCommitsSince(String? tag, String path) async {
    final range = tag != null ? '$tag..HEAD' : 'HEAD';
    final result = await Process.run('git', [
      'log',
      range,
      '--format=%s',
      '--',
      path,
    ]);
    if (result.exitCode == 0) {
      final out = result.stdout.toString().trim();
      if (out.isEmpty) return [];
      return out.split('\n');
    }
    return [];
  }
}

/// Thrown by [VersionPlanner.planBumps] when breaking commits would bump a
/// >=1.0 package to a new major version and `allowMajor` is off.
class MajorBumpException implements Exception {
  /// One entry per offending package, e.g. `genkit 1.3.0 -> 2.0.0`, followed
  /// by the breaking commits that caused it.
  final List<String> details;

  MajorBumpException(this.details);

  @override
  String toString() =>
      'Refusing to release new major versions (pass --allow-major if '
      'intended):\n${details.join('\n')}';
}

class VersionPlanner {
  final Workspace workspace;
  final GitService git;
  final String? rcTag;
  final bool graduate;

  /// Allow breaking commits to bump a >=1.0 package to a new major version.
  /// Floor bumps are always allowed; they are an explicit, reviewed decision.
  final bool allowMajor;

  /// Packages whose planned bump comes from a floor, populated by [planBumps].
  final Set<String> floorBumps = {};

  /// Non-fatal issues found by [planBumps], meant to be printed to the user.
  final List<String> warnings = [];

  VersionPlanner(
    this.workspace,
    this.git, {
    this.rcTag,
    this.graduate = false,
    this.allowMajor = false,
  });

  Future<Map<String, Version>> planBumps() async {
    final proposedBumps = <String, Version>{};
    final breakingCommits = <String, List<String>>{};
    floorBumps.clear();
    warnings.clear();

    for (final pkg in workspace.packages.values) {
      if (pkg.publishToNone) continue;

      // Floors are compared against the base version, so a 1.0.0-rc.1 has
      // already reached a 1.0.0 floor and later --rc runs go to rc.2 instead
      // of resetting to rc.1. Graduate only promotes existing pre-releases.
      final floor = workspace.floors[pkg.name];
      if (floor != null && _base(pkg.version) < floor) {
        if (graduate) {
          // Skip rather than graduate: 0.17.0-rc.1 -> 0.17.0 would publish a
          // stable release below the floor.
          warnings.add(
            '${pkg.name} ${pkg.version} is below its floor $floor, but '
            '--graduate does not apply floors. Run an --rc release first.',
          );
          continue;
        } else {
          proposedBumps[pkg.name] = rcTag != null
              ? Version(floor.major, floor.minor, floor.patch, pre: '$rcTag.1')
              : floor;
          floorBumps.add(pkg.name);
          continue;
        }
      }

      final currentTagName = '${pkg.name}-v${pkg.version}';
      final currentTagExists = await git.tagExists(currentTagName);

      final latestTag = await git.getLatestTag(pkg.name);

      final commitMessages = await git.getCommitsSince(latestTag, pkg.path);
      breakingCommits[pkg.name] = [
        for (final msg in commitMessages)
          if (ConventionalCommit.parse(msg).isBreaking) msg,
      ];

      // A pre-release that's already tagged with no new commits is exactly the
      // case `--graduate` promotes to stable, so don't short-circuit it here.
      if (currentTagExists &&
          commitMessages.isEmpty &&
          !(graduate && pkg.version.isPreRelease)) {
        continue;
      }
      if (commitMessages.isEmpty && !graduate && rcTag == null) continue;

      var maxBump = BumpType.none;
      for (final msg in commitMessages) {
        final commit = ConventionalCommit.parse(msg);
        if (commit.bumpType > maxBump) {
          maxBump = commit.bumpType;
        }
      }

      if (maxBump == BumpType.none && !graduate && rcTag == null) continue;

      final current = pkg.version;
      var next = current;

      if (graduate) {
        if (!current.isPreRelease) continue;
        next = Version(current.major, current.minor, current.patch);
      } else if (rcTag != null) {
        if (current.isPreRelease &&
            current.preRelease.isNotEmpty &&
            current.preRelease.first == rcTag) {
          final rcNum =
              (current.preRelease.length > 1 && current.preRelease[1] is int)
              ? current.preRelease[1] as int
              : 0;
          next = Version(
            current.major,
            current.minor,
            current.patch,
            pre: '$rcTag.${rcNum + 1}',
          );
        } else {
          next = evaluateBaseBump(
            current,
            maxBump == BumpType.none ? BumpType.patch : maxBump,
          );
          next = Version(next.major, next.minor, next.patch, pre: '$rcTag.1');
        }
      } else {
        if (maxBump == BumpType.none) continue;
        next = evaluateBaseBump(current, maxBump);
      }

      proposedBumps[pkg.name] = next;
    }

    // Propagate downstream bumps
    bool changed;
    do {
      changed = false;
      for (final pkg in workspace.packages.values) {
        if (pkg.publishToNone) continue;
        if (proposedBumps.containsKey(pkg.name)) continue;
        // Only reachable with --graduate (otherwise below-floor packages are
        // already in proposedBumps); don't graduate them via a dependency.
        if (_isBelowFloor(pkg)) continue;

        // Only regular deps propagate: dev deps don't affect consumers of the
        // published package. VersionApplier still rewrites dev dep
        // constraints, it just doesn't bump the version for them.
        var hasBumpedDep = false;
        for (final depName in pkg.dependencies.keys) {
          if (proposedBumps.containsKey(depName)) {
            hasBumpedDep = true;
            break;
          }
        }

        if (hasBumpedDep) {
          Version next;
          if (graduate && pkg.version.isPreRelease) {
            next = Version(
              pkg.version.major,
              pkg.version.minor,
              pkg.version.patch,
            );
          } else {
            next = evaluateBaseBump(pkg.version, BumpType.patch);
            if (rcTag != null) {
              if (pkg.version.isPreRelease &&
                  pkg.version.preRelease.isNotEmpty &&
                  pkg.version.preRelease.first == rcTag) {
                final rcNum =
                    (pkg.version.preRelease.length > 1 &&
                        pkg.version.preRelease[1] is int)
                    ? pkg.version.preRelease[1] as int
                    : 0;
                next = Version(
                  pkg.version.major,
                  pkg.version.minor,
                  pkg.version.patch,
                  pre: '$rcTag.${rcNum + 1}',
                );
              } else {
                next = Version(
                  next.major,
                  next.minor,
                  next.patch,
                  pre: '$rcTag.1',
                );
              }
            }
          }
          proposedBumps[pkg.name] = next;
          changed = true;
        }
      }
    } while (changed);

    _checkMajors(proposedBumps, breakingCommits);
    _checkZeroXDependencies(proposedBumps);

    return proposedBumps;
  }

  /// A mistaken major on pub.dev can't be undone, and commits are attributed
  /// by path rather than scope (a `refactor(genkit_openai)!:` touching
  /// packages/genkit counts for genkit), so majors on >=1.0 packages require
  /// an explicit opt-in.
  void _checkMajors(
    Map<String, Version> bumps,
    Map<String, List<String>> breakingCommits,
  ) {
    if (allowMajor) return;
    final details = <String>[];
    for (final MapEntry(key: name, value: next) in bumps.entries) {
      if (floorBumps.contains(name)) continue;
      final current = workspace.packages[name]!.version;
      if (current.major >= 1 && next.major > current.major) {
        details.add('  $name $current -> $next');
        for (final msg in breakingCommits[name] ?? const <String>[]) {
          details.add('    $msg');
        }
      }
    }
    if (details.isNotEmpty) throw MajorBumpException(details);
  }

  /// Warns when a >=1.0 package has a regular dependency on a 0.x workspace
  /// package: if the stable package's public API exposes the 0.x package's
  /// types, a breaking 0.x release forces a major on the stable one.
  void _checkZeroXDependencies(Map<String, Version> bumps) {
    Version finalVersion(Package pkg) => bumps[pkg.name] ?? pkg.version;

    for (final pkg in workspace.packages.values) {
      if (pkg.publishToNone || finalVersion(pkg).major < 1) continue;
      for (final depName in pkg.dependencies.keys) {
        final dep = workspace.packages[depName];
        if (dep == null || dep.publishToNone) continue;
        final depVersion = finalVersion(dep);
        if (depVersion.major == 0) {
          warnings.add(
            '${pkg.name} ${finalVersion(pkg)} depends on $depName $depVersion '
            '(0.x). Fine unless ${pkg.name} exposes $depName types in its '
            'public API.',
          );
        }
      }
    }
  }

  static Version _base(Version v) => Version(v.major, v.minor, v.patch);

  bool _isBelowFloor(Package pkg) {
    final floor = workspace.floors[pkg.name];
    return floor != null && _base(pkg.version) < floor;
  }

  Version evaluateBaseBump(Version current, BumpType bump) {
    if (bump == BumpType.none) return current;
    if (current.major == 0) {
      // 0.x.y logic
      if (bump == BumpType.major) return current.nextMinor;
      if (bump == BumpType.minor) return current.nextPatch;
      if (bump == BumpType.patch) return current.nextPatch;
    } else {
      if (bump == BumpType.major) return current.nextMajor;
      if (bump == BumpType.minor) return current.nextMinor;
      if (bump == BumpType.patch) return current.nextPatch;
    }
    return current;
  }
}

/// Runs `api_summary` with [flag] (`--check` or `--write`) in [packagePath].
typedef ApiSummaryRunner =
    Future<void> Function(String packagePath, String flag);

/// Runs `dart run api_summary [flag]` in [packagePath], throwing on failure.
Future<void> runApiSummary(String packagePath, String flag) async {
  final args = ['run', 'api_summary', flag];
  final result = await Process.run('dart', args, workingDirectory: packagePath);
  if (result.exitCode != 0) {
    throw ProcessException(
      'dart',
      args,
      'api_summary $flag failed in ${p.normalize(packagePath)}:\n'
          '${result.stdout}${result.stderr}',
      result.exitCode,
    );
  }
}

class VersionApplier {
  final Workspace workspace;
  final GitService git;
  final bool graduate;
  final ApiSummaryRunner apiSummary;

  VersionApplier(
    this.workspace,
    this.git, {
    this.graduate = false,
    this.apiSummary = runApiSummary,
  });

  /// Applies [bumps] and returns the names of the packages it modified.
  ///
  /// Every package to modify that has an `api.txt` must match it before any
  /// file is written, and gets it regenerated once every pubspec is written,
  /// since it records the package's version constant and dependency
  /// constraints.
  Future<Set<String>> apply(Map<String, Version> bumps) async {
    for (final pkg in workspace.packages.values) {
      final touched =
          bumps.containsKey(pkg.name) || bumps.keys.any(pkg.dependsOn);
      if (touched && await File(p.join(pkg.path, 'api.txt')).exists()) {
        await apiSummary(pkg.path, '--check');
      }
    }

    final modifiedPackages = <String>{};

    for (final pkg in workspace.packages.values) {
      final newVersion = bumps[pkg.name];
      var needsDepUpdate = false;

      for (final depName in bumps.keys) {
        if (pkg.dependsOn(depName)) {
          needsDepUpdate = true;
          break;
        }
      }

      if (newVersion == null && !needsDepUpdate) continue;

      modifiedPackages.add(pkg.name);

      var pubspecContent = pkg.pubspecContent;
      final pubspecFile = File(p.join(pkg.path, 'pubspec.yaml'));

      if (newVersion != null) {
        print('Updating ${pkg.name} to $newVersion...');
        pubspecContent = pubspecContent.replaceAll(
          RegExp(r'^version:\s*.*$', multiLine: true),
          'version: $newVersion',
        );
      } else {
        print('Updating dependencies for ${pkg.name}...');
      }

      if (needsDepUpdate) {
        for (final depBump in bumps.entries) {
          final depName = depBump.key;
          if (pkg.dependsOn(depName)) {
            final depNewVersion = depBump.value;
            // Capture the existing constraint value so we can preserve its
            // style. The whitespace around the value is restricted to spaces
            // and tabs (not newlines) and an inline value is required, so
            // multi-line path/git deps (where the line is just `name:` with
            // the config on following lines) are intentionally not matched and
            // left untouched.
            final depRegex = RegExp(
              '^([ \\t]+)$depName:[ \\t]*(\\S.*?)[ \\t]*\$',
              multiLine: true,
            );
            pubspecContent = pubspecContent.replaceAllMapped(depRegex, (m) {
              final indent = m[1];
              final existing = m[2]!;
              // Detect a tight, patch-width range (e.g. ">=0.1.3 <0.1.4") by
              // parsing the constraint rather than pattern-matching its surface
              // syntax. This avoids misclassifying broader ranges (e.g.
              // ">=1.0.0" or ">=1.0.0 <2.0.0", or a caret like ^1.0.0) as
              // tight. Tightly-coupled codegen packages use this so a builder
              // tracks its runtime's feature range, not its breaking range.
              var isTightRange = false;
              try {
                final cleaned = existing
                    .replaceAll('"', '')
                    .replaceAll("'", '')
                    .trim();
                final constraint = VersionConstraint.parse(cleaned);
                if (constraint is VersionRange) {
                  final min = constraint.min;
                  final max = constraint.max;
                  if (min != null && max != null) {
                    // pub_semver normalizes an exclusive upper bound like
                    // `<0.1.4` to a phantom pre-release `0.1.4-0`, so compare
                    // against the base (pre-release-stripped) version of max.
                    final maxBase = Version(max.major, max.minor, max.patch);
                    // Strip any pre-release from the lower bound before taking
                    // nextPatch: for a pre-release min like `0.2.0-rc.0`,
                    // `min.nextPatch` is `0.2.0` (the base release), but the
                    // intended patch-width upper bound is `0.2.1`. So compute
                    // the next patch of the base version of min instead.
                    final minBase = Version(min.major, min.minor, min.patch);
                    isTightRange = maxBase == minBase.nextPatch;
                  }
                }
              } catch (_) {
                // Unparseable constraint; fall back to caret.
              }
              if (isTightRange) {
                final base = Version(
                  depNewVersion.major,
                  depNewVersion.minor,
                  depNewVersion.patch,
                );
                final upper = base.nextPatch; // X.Y.(Z+1)
                return '$indent$depName: ">=$depNewVersion <$upper"';
              }
              return '$indent$depName: ^$depNewVersion';
            });
          }
        }
      }

      await pubspecFile.writeAsString(pubspecContent);

      if (newVersion != null) {
        // Keep the genkit package's Dart version constant
        // (lib/src/version.dart) in sync with the pubspec version so runtime
        // code that reports the version (headers, reflection, etc.) matches
        // what was published. No-op for other packages.
        await _updateVersionDart(pkg, newVersion);

        // Extract commits to build Changelog. On graduate we aggregate the
        // whole rc cycle by walking back to the last *stable* tag; the window
        // since the latest (rc) tag would be empty and produce a hollow entry.
        final sinceTag = graduate
            ? await git.getLatestStableTag(pkg.name)
            : await git.getLatestTag(pkg.name);
        final commitMessages = await git.getCommitsSince(sinceTag, pkg.path);
        final changelogEntry = _buildChangelogEntry(newVersion, commitMessages);

        // Write Changelog
        final changelogFile = File(p.join(pkg.path, 'CHANGELOG.md'));
        if (await changelogFile.exists()) {
          var existing = await changelogFile.readAsString();
          if (_hasVersionHeader(existing, newVersion)) {
            print(
              'Changelog for $newVersion already exists in ${pkg.name}. Skipping.',
            );
          } else {
            // On graduate, drop the intermediate `## X.Y.Z-rc.*` sections so
            // the published changelog carries a single stable entry aggregating
            // the whole rc cycle rather than leaving rc noise behind.
            if (graduate) {
              existing = _stripPreReleaseSections(existing, newVersion);
            }
            await changelogFile.writeAsString('$changelogEntry\n$existing');
          }
        } else {
          await changelogFile.writeAsString(changelogEntry);
        }
      }
    }

    for (final name in modifiedPackages) {
      final pkg = workspace.packages[name]!;
      if (await File(p.join(pkg.path, 'api.txt')).exists()) {
        print('Regenerating ${p.normalize(p.join(pkg.path, 'api.txt'))}...');
        await apiSummary(pkg.path, '--write');
      }
    }

    return modifiedPackages;
  }

  /// Rewrites the `genkit` package's Dart version constant
  /// (lib/src/version.dart) to match [newVersion].
  ///
  /// Only the `genkit` package carries this constant (`genkitVersion`), which
  /// is reported at runtime via request headers and reflection, so it must
  /// stay in sync with the published pubspec version. Other packages have no
  /// such file and are intentionally skipped.
  Future<void> _updateVersionDart(Package pkg, Version newVersion) async {
    if (pkg.name != 'genkit') return;

    final versionFile = File(p.join(pkg.path, 'lib', 'src', 'version.dart'));
    if (!await versionFile.exists()) return;

    final content = await versionFile.readAsString();
    // Match a top-level version constant, optionally with a type annotation
    // (e.g. `const String genkitVersion = '...';`). Group 2 captures the
    // opening quote and is reused as a backreference (\2) for the closing
    // quote so the two always match.
    final constRegex = RegExp(
      r'''^(const\s+[^=]*[Vv]ersion\s*=\s*)(['"])[^'"]*\2(\s*;)''',
      multiLine: true,
    );

    if (!constRegex.hasMatch(content)) {
      print(
        'Warning: ${p.relative(versionFile.path)} exists but no version '
        'constant was found. Skipping.',
      );
      return;
    }

    final updated = content.replaceFirstMapped(
      constRegex,
      (m) => '${m[1]}${m[2]}$newVersion${m[2]}${m[3]}',
    );
    if (updated != content) {
      print('Updating ${p.relative(versionFile.path)} to $newVersion...');
      await versionFile.writeAsString(updated);
    }
  }

  String _buildChangelogEntry(Version version, List<String> commitMessages) {
    final filteredMessages = _filterReverts(commitMessages);

    final breaking = <String>[];
    final feats = <String>[];
    final fixes = <String>[];
    final others = <String>[];

    for (final msg in filteredMessages) {
      final commit = ConventionalCommit.parse(msg);
      if (commit.type == 'chore' && !commit.isBreaking) continue;

      if (commit.isBreaking) {
        breaking.add(commit.message);
      } else if (commit.type == 'feat') {
        feats.add(commit.message);
      } else if (commit.type == 'fix') {
        fixes.add(commit.message);
      } else {
        others.add(commit.message);
      }
    }

    // If there is nothing user-facing to report (no commits at all, as in a pure
    // dependency-propagation bump, or only chores), fall back to a generic
    // dependency note rather than emitting a bare header.
    if (breaking.isEmpty && feats.isEmpty && fixes.isEmpty && others.isEmpty) {
      return '## $version\n\n - updated internal dependencies.\n';
    }

    final buf = StringBuffer();
    buf.writeln('## $version\n');

    if (breaking.isNotEmpty) {
      buf.writeln('### Breaking Changes\n');
      for (final msg in breaking) {
        buf.writeln(' - $msg');
      }
      buf.writeln();
    }
    if (feats.isNotEmpty) {
      buf.writeln('### Features\n');
      for (final msg in feats) {
        buf.writeln(' - $msg');
      }
      buf.writeln();
    }
    if (fixes.isNotEmpty) {
      buf.writeln('### Fixes\n');
      for (final msg in fixes) {
        buf.writeln(' - $msg');
      }
      buf.writeln();
    }
    if (others.isNotEmpty) {
      buf.writeln('### Other Changes\n');
      for (final msg in others) {
        buf.writeln(' - $msg');
      }
      buf.writeln();
    }

    return buf.toString();
  }

  List<String> _filterReverts(List<String> messages) {
    final toSkip = List<bool>.filled(messages.length, false);

    for (var i = 0; i < messages.length; i++) {
      final msg = messages[i];
      if (msg.startsWith('Revert "') && msg.endsWith('"')) {
        final original = msg.substring(8, msg.length - 1);
        // Look for the original message to cancel out
        for (var j = 0; j < messages.length; j++) {
          if (!toSkip[j] && messages[j] == original) {
            toSkip[i] = true;
            toSkip[j] = true;
            break;
          }
        }
      }
    }

    return [
      for (int i = 0; i < messages.length; i++)
        if (!toSkip[i]) messages[i],
    ];
  }

  /// Whether the changelog already has a section header for exactly [version].
  ///
  /// Matches a whole `## X.Y.Z` header line, so `## 0.16.0` does not
  /// false-positive against an existing `## 0.16.0-rc.2` line (a plain
  /// substring check would).
  bool _hasVersionHeader(String changelog, Version version) {
    final headerRegex = RegExp(
      '^## ${RegExp.escape(version.toString())}\\s*\$',
      multiLine: true,
    );
    return headerRegex.hasMatch(changelog);
  }

  /// Removes intermediate `## X.Y.Z-<pre>` sections whose base version equals
  /// [stableVersion], used on graduate so the rc entries (e.g. `0.16.0-rc.1`,
  /// `0.16.0-rc.2`) don't linger once `0.16.0` aggregates their contents. A
  /// section spans its header up to (but not including) the next version header.
  String _stripPreReleaseSections(String changelog, Version stableVersion) {
    final base =
        '${stableVersion.major}.${stableVersion.minor}.'
        '${stableVersion.patch}';
    // Header line for a pre-release of this base, e.g. `## 0.16.0-rc.2`, then
    // everything up to the next version header (or end of file). The lookahead
    // only stops at real version headers (`## X.Y.Z`), not at any `## ` line, so
    // `##`-prefixed lines inside a section's code blocks don't cut it short.
    final sectionRegex = RegExp(
      '^## ${RegExp.escape(base)}-[^\\n]*\\n(?:(?!^## \\d+\\.\\d+\\.\\d+).*\\n?)*',
      multiLine: true,
    );

    return changelog.replaceAll(sectionRegex, '');
  }
}

void main(List<String> args) async {
  final parser = ArgParser()
    ..addOption(
      'rc',
      help: 'Create an RC release with the given tag (e.g. beta)',
    )
    ..addFlag(
      'graduate',
      abbr: 'g',
      help: 'Graduate RC to a stable release',
      negatable: false,
    )
    ..addFlag(
      'allow-major',
      help:
          'Allow breaking changes to bump a >=1.0 package to a new major '
          'version',
      negatable: false,
    )
    ..addFlag(
      'dry-run',
      help: 'Preview changes without applying them',
      negatable: false,
    )
    ..addFlag(
      'commit',
      help: 'Create a commit with the version bumps',
      defaultsTo: true,
    )
    ..addFlag(
      'tags',
      help: 'Create git tags for the bumped versions',
      defaultsTo: true,
    )
    ..addFlag(
      'help',
      abbr: 'h',
      help: 'Print this usage information',
      negatable: false,
    );

  late final ArgResults parsedArgs;
  try {
    parsedArgs = parser.parse(args);
  } on FormatException catch (e) {
    print(e.message);
    print(parser.usage);
    exit(1);
  }

  if (parsedArgs['help'] == true) {
    print(parser.usage);
    exit(0);
  }

  // Support optionally passing the path to a custom packages.yaml config.
  final configPath = parsedArgs.rest.isNotEmpty
      ? parsedArgs.rest.first
      : 'packages.yaml';

  final Workspace workspace;
  try {
    workspace = await Workspace.load(configPath);
  } on FormatException catch (e) {
    print('Error in $configPath: ${e.message}');
    exit(1);
  }
  print('Loaded ${workspace.packages.length} packages from $configPath.');

  final git = GitService();
  final rcTag = parsedArgs['rc'] as String?;
  final graduate = parsedArgs['graduate'] as bool;
  final planner = VersionPlanner(
    workspace,
    git,
    rcTag: rcTag,
    graduate: graduate,
    allowMajor: parsedArgs['allow-major'] as bool,
  );

  final Map<String, Version> bumps;
  try {
    bumps = await planner.planBumps();
  } on MajorBumpException catch (e) {
    print('\nError: $e');
    exit(1);
  }

  for (final warning in planner.warnings) {
    print('Warning: $warning');
  }

  if (bumps.isEmpty) {
    print('No changes found. Nothing to bump.');
    return;
  }

  print('\nProposed Bumps:');
  for (final entry in bumps.entries) {
    final cur = workspace.packages[entry.key]!.version;
    final reason = planner.floorBumps.contains(entry.key) ? ' (floor)' : '';
    print('  ${entry.key}: $cur -> ${entry.value}$reason');
  }

  if (parsedArgs['dry-run'] == true) {
    print('\n--- Changelog Previews ---');
    final applier = VersionApplier(workspace, git, graduate: graduate);
    for (final entry in bumps.entries) {
      final pkgName = entry.key;
      final newVersion = entry.value;
      final pkg = workspace.packages[pkgName]!;
      // Mirror apply(): on graduate, aggregate commits since the last stable
      // tag so the preview reflects the real (collapsed) stable entry.
      final sinceTag = graduate
          ? await git.getLatestStableTag(pkg.name)
          : await git.getLatestTag(pkg.name);
      final commitMessages = await git.getCommitsSince(sinceTag, pkg.path);
      final changelogEntry = applier._buildChangelogEntry(
        newVersion,
        commitMessages,
      );
      print('\nPackage: $pkgName');
      print(changelogEntry.trimRight());
      print('--------------------------');
    }
    print('\nDry run complete. No files were changed.');
    return;
  }

  // Apply bumps and generate changelog
  final applier = VersionApplier(workspace, git, graduate: graduate);
  final modifiedPackages = await applier.apply(bumps);

  if (!(parsedArgs['commit'] as bool)) {
    print('\nSkipping git commit due to --no-commit flag.');
    return;
  }

  print('\nCreating git commit...');
  final addResult = await Process.run('git', ['add', 'packages.yaml']);
  if (addResult.exitCode != 0) {
    print('Warning: Failed to stage packages.yaml: ${addResult.stderr}');
  }
  for (final pkgName in modifiedPackages) {
    final pkg = workspace.packages[pkgName]!;
    await Process.run('git', ['add', p.join(pkg.path, 'pubspec.yaml')]);
    final apiTxt = File(p.join(pkg.path, 'api.txt'));
    if (await apiTxt.exists()) {
      await Process.run('git', ['add', apiTxt.path]);
    }
    if (bumps.containsKey(pkgName)) {
      await Process.run('git', ['add', p.join(pkg.path, 'CHANGELOG.md')]);
      // The genkit package keeps a Dart version constant in sync; stage it too.
      if (pkgName == 'genkit') {
        final versionDart = File(
          p.join(pkg.path, 'lib', 'src', 'version.dart'),
        );
        if (await versionDart.exists()) {
          await Process.run('git', ['add', versionDart.path]);
        }
      }
    }
  }

  final commitResult = await Process.run('git', [
    'commit',
    '-m',
    'chore(release): publish packages',
  ]);
  if (commitResult.exitCode != 0) {
    print('Warning: Failed to create git commit. ${commitResult.stderr}');
    return;
  }

  if (!(parsedArgs['tags'] as bool)) {
    print('\nSkipping git tags due to --no-tags flag.');
    return;
  }
  print('\nCreating git tags...');
  for (final entry in bumps.entries) {
    final pkgName = entry.key;
    final newVersion = entry.value;
    final tagName = '$pkgName-v$newVersion';

    if (await git.tagExists(tagName)) {
      print('Tag $tagName already exists. Skipping.');
      continue;
    }

    final tagResult = await Process.run('git', [
      'tag',
      '-a',
      tagName,
      '-m',
      'Release $tagName',
    ]);

    if (tagResult.exitCode != 0) {
      print('Warning: Failed to create tag $tagName: ${tagResult.stderr}');
    } else {
      print('Created annotated tag $tagName');
    }
  }

  print('Done!');
}
