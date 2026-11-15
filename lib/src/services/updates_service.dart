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

  /// When `shorebird upgrade` started, until it ends: the checkout is
  /// changing, so a check leaves it alone.
  DateTime? updatingSince;

  /// Lumide doesn't say when a terminal closes, so an update whose terminal
  /// was closed counts as over after this.
  static const updateTimeout = Duration(minutes: 10);

  bool get isUpdating => switch (updatingSince) {
        final since? => DateTime.now().difference(since) < updateTimeout,
        null => false,
      };

  Future<ShorebirdUpdate?>? _checking;

  static const _pubspec = 'packages/shorebird_cli/pubspec.yaml';

  /// Checks the install of [executable] for an update. Finds none for an
  /// install that isn't a git checkout on `stable`, such as one on `main`
  /// that someone keeps by hand, or when the network is down.
  Future<ShorebirdUpdate?> check(String executable) =>
      _checking ??= _check(executable).whenComplete(() => _checking = null);

  Future<ShorebirdUpdate?> _check(String executable) async {
    if (isUpdating) {
      return available;
    }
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

    // A fetch on a stalled network gives up after 30 s, and never asks for
    // credentials in a terminal no one sees.
    await _git(root, [
      '-c',
      'http.lowSpeedLimit=1000',
      '-c',
      'http.lowSpeedTime=30',
      'fetch',
      '--quiet',
      'origin',
      'stable',
    ]);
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
      final result = await _shell.run(
        'git',
        ['-C', root, ...arguments],
        environment: const {'GIT_TERMINAL_PROMPT': '0'},
      );
      if (result.exitCode != 0) {
        return null;
      }
      return result.stdout.trim();
    } catch (_) {
      return null;
    }
  }
}
