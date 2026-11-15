import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:path/path.dart' as p;

/// A Shorebird newer than the one installed.
typedef ShorebirdUpdate = ({String current, String latest});

/// Finds out whether a newer Shorebird is out, the way `shorebird` itself
/// does: its install is a git checkout of the `stable` branch, so it
/// fetches that branch and reads the version on it.
class UpdatesService {
  UpdatesService(this._shell);

  final LumideShell _shell;

  /// The update found by the last [check], if any.
  ShorebirdUpdate? available;

  static const _pubspec = 'packages/shorebird_cli/pubspec.yaml';

  /// Checks the install of [executable] for an update. Finds none for an
  /// install that isn't a git checkout on `stable`, such as one on `main`
  /// that someone keeps by hand, or when the network is down.
  Future<ShorebirdUpdate?> check(String executable) async {
    final root = installRoot(executable);
    if (root == null) {
      return available = null;
    }

    final branch = await _git(root, ['rev-parse', '--abbrev-ref', 'HEAD']);
    if (branch != 'stable') {
      return available = null;
    }
    final current = versionIn(await _git(root, ['show', 'HEAD:$_pubspec']));
    if (current == null) {
      return available = null;
    }

    await _git(root, ['fetch', '--quiet', 'origin', 'stable']);
    final latest = versionIn(
      await _git(root, ['show', '@{upstream}:$_pubspec']),
    );
    return available = newer(current: current, latest: latest);
  }

  /// [latest] when it is newer than [current].
  static ShorebirdUpdate? newer({
    required String current,
    required String? latest,
  }) {
    if (latest == null || isAtLeast(current, latest)) {
      return null;
    }
    return (current: current, latest: latest);
  }

  /// The git checkout `executable` runs from: `<root>/bin/shorebird`, also
  /// through a link on `PATH`.
  static String? installRoot(String executable) {
    try {
      final resolved = io.File(executable).resolveSymbolicLinksSync();
      final root = p.dirname(p.dirname(resolved));
      if (!io.Directory(p.join(root, '.git')).existsSync()) {
        return null;
      }
      return root;
    } on io.FileSystemException {
      return null;
    }
  }

  /// The `version:` of a pubspec.
  static String? versionIn(String? pubspec) => switch (pubspec) {
        final pubspec? => RegExp(r'^version:\s*(\S+)', multiLine: true)
            .firstMatch(pubspec)
            ?.group(1),
        null => null,
      };

  Future<String?> _git(String root, List<String> arguments) async {
    try {
      final result = await _shell.run('git', ['-C', root, ...arguments]);
      if (result.exitCode != 0) {
        return null;
      }
      return result.stdout.trim();
    } catch (_) {
      return null;
    }
  }
}
