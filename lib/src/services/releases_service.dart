import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint_reader.dart';
import 'package:lumide_shorebird/src/project/pubspec.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';

/// A project's releases on Shorebird, kept for a few minutes.
class ReleasesService {
  ReleasesService(
    this._cli, {
    this.maxAge = const Duration(minutes: 5),
    this.onListed,
  });

  final ShorebirdCli _cli;
  final Duration maxAge;

  /// Called with a project's releases each time Shorebird lists them.
  final Future<void> Function(
    ShorebirdProject project,
    List<ShorebirdRelease> releases,
  )? onListed;
  final _cache = <String, (DateTime, List<ShorebirdRelease>)>{};

  /// The CLI version the last answer came with.
  String? cliVersion;

  /// [project]'s releases for [flavor], newest first, or the failure.
  Future<(List<ShorebirdRelease>?, ShorebirdFailure?)> list(
    ShorebirdProject project, {
    String? flavor,
    bool refresh = false,
  }) async {
    final key = '${project.root}|${flavor ?? ''}';
    if (_cache[key] case (final at, final releases)
        when !refresh && DateTime.now().difference(at) < maxAge) {
      return (releases, null);
    }

    final result = await _cli.run(
      [
        'releases',
        'list',
        if (flavor != null) ...['--flavor', flavor]
      ],
      workingDirectory: project.root,
    );
    cliVersion = result.cliVersion ?? cliVersion;
    switch (result) {
      case ShorebirdSuccess(:final data):
        final releases = ShorebirdRelease.listFrom(data);
        _cache[key] = (DateTime.now(), releases);
        await onListed?.call(project, releases);
        return (releases, null);
      case final ShorebirdFailure failure:
        return (null, failure);
    }
  }

  /// [project]'s releases for [flavor] if they were loaded, without
  /// asking Shorebird.
  List<ShorebirdRelease>? cached(ShorebirdProject project, {String? flavor}) =>
      _cache['${project.root}|${flavor ?? ''}']?.$2;

  /// Forgets [project]'s releases, after a release or patch.
  void forget(ShorebirdProject project) =>
      _cache.removeWhere((key, _) => key.startsWith('${project.root}|'));

  /// Forgets every answer, once Shorebird itself changed.
  void reset() {
    _cache.clear();
    cliVersion = null;
  }

  /// The platforms of [platforms] that [releases] already has [version]
  /// released for.
  static List<String> takenPlatforms(
    List<ShorebirdRelease> releases,
    String version,
    List<String> platforms,
  ) {
    final released =
        releases.where((release) => release.version == version).firstOrNull;
    return [
      for (final platform in platforms)
        if (released?.activePlatforms.contains(platform) ?? false) platform,
    ];
  }

  /// The first version after [version] that [releases] hasn't released
  /// for any of [platforms], counting up as [Pubspec.nextVersion] does;
  /// null when [version] can't be counted up.
  static String? nextFreeVersion(
    List<ShorebirdRelease> releases,
    String version,
    List<String> platforms,
  ) {
    var candidate = Pubspec.nextVersion(version);
    for (var tries = 0; candidate != null && tries < 1000; tries++) {
      if (takenPlatforms(releases, candidate, platforms).isEmpty) {
        return candidate;
      }
      candidate = Pubspec.nextVersion(candidate);
    }
    return null;
  }

  /// Tag names a release [version] is commonly tagged with, best first.
  static List<String> tagCandidates(String version, {String? flavor}) {
    final name = version.split('+').first;
    final versions = {
      version,
      version.replaceAll('+', '-'),
      version.replaceAll('+', '_'),
      name,
    };
    return [
      for (final value in versions) ...[
        'v$value',
        value,
        'release/$value',
        'release-$value',
        if (flavor != null) ...[
          '$flavor-v$value',
          '$flavor/v$value',
          '$flavor-$value',
          'v$value-$flavor',
        ],
      ],
    ];
  }

  /// The tag release [version] was likely built from, if the repository
  /// has one.
  static Future<String?> findTag(
    GitRun git,
    String version, {
    String? flavor,
  }) async {
    final listed = await git(['tag', '--list']);
    if (listed.exitCode != 0) {
      return null;
    }
    final tags = listed.stdout.split('\n').map((tag) => tag.trim()).toSet();
    for (final candidate in tagCandidates(version, flavor: flavor)) {
      if (tags.contains(candidate)) {
        return candidate;
      }
    }
    return null;
  }
}
