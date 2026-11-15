import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_patch.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';

/// An app's patches and tracks, from the CLI.
class PatchesService {
  PatchesService(this._cli, {this.maxAge = const Duration(minutes: 5)});

  final ShorebirdCli _cli;
  final Duration maxAge;
  final _tracks = <String, (DateTime, List<String>)>{};

  /// The tracks every app can use, for when Shorebird can't be asked:
  /// staging is made by the first patch to it.
  static const fallbackTracks = ['staging', 'stable'];

  /// The patches of release [version], newest first, or the failure.
  Future<(List<ShorebirdPatch>?, ShorebirdFailure?)> list(
    ShorebirdProject project,
    String version, {
    String? flavor,
  }) async {
    final result = await _cli.run(
      [
        'patches',
        'list',
        '--release-version',
        version,
        if (flavor != null) ...['--flavor', flavor],
      ],
      workingDirectory: project.root,
    );
    return switch (result) {
      ShorebirdSuccess(:final data) => (ShorebirdPatch.listFrom(data), null),
      final ShorebirdFailure failure => (null, failure),
    };
  }

  /// [project]'s tracks for [flavor] in the order to offer them: staging,
  /// beta, stable, then the rest by name. Staging is always offered, since
  /// a patch to it makes it. Falls back to [fallbackTracks].
  Future<List<String>> tracks(
    ShorebirdProject project, {
    String? flavor,
    bool refresh = false,
  }) async {
    final key = '${project.root}|${flavor ?? ''}';
    if (_tracks[key] case (final at, final tracks)
        when !refresh && DateTime.now().difference(at) < maxAge) {
      return tracks;
    }

    final result = await _cli.run(
      [
        'channels',
        'list',
        if (flavor != null) ...['--flavor', flavor]
      ],
      workingDirectory: project.root,
    );
    if (result case ShorebirdSuccess(:final data)) {
      final tracks = ordered({
        'staging',
        ...switch (data['channels']) {
          final List channels => [
              for (final channel in channels)
                if (channel case {'name': final String name}) name,
            ],
          _ => const <String>[],
        },
      });
      _tracks[key] = (DateTime.now(), tracks);
      return tracks;
    }
    return fallbackTracks;
  }

  /// Forgets [project]'s tracks, after one is made.
  void forget(ShorebirdProject project) =>
      _tracks.removeWhere((key, _) => key.startsWith('${project.root}|'));

  /// [tracks] as they are offered: staging, beta, stable, then the rest by
  /// name.
  static List<String> ordered(Iterable<String> tracks) {
    const known = ['staging', 'beta', 'stable'];
    final others = tracks.where((track) => !known.contains(track)).toList()
      ..sort();
    return [
      for (final track in known)
        if (tracks.contains(track)) track,
      ...others,
    ];
  }
}
