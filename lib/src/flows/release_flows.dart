import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline.dart';
import 'package:lumide_shorebird/src/cli/native_check.dart';
import 'package:lumide_shorebird/src/cli/shorebird_flutter.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint.dart';
import 'package:lumide_shorebird/src/flows/pickers.dart';
import 'package:lumide_shorebird/src/project/build_profile.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/releases_service.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';

/// Release, Patch and Check Patch.
class ReleaseFlows {
  ReleaseFlows(this._controller)
      : _pickers = Pickers(_controller.context.window);

  final ShorebirdController _controller;
  final Pickers _pickers;

  LumideWindow get _window => _controller.context.window;

  /// `shorebird release`, with the project's Flutter and a run
  /// configuration's build, then keeps the release's fingerprint.
  Future<void> release() async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return;
    }
    var version = project.pubspec.version;
    if (version == null) {
      await _say(
        'Add a version to pubspec.yaml, such as 1.0.0+1: it names the '
        'release.',
        type: MessageType.warning,
      );
      return;
    }

    final platforms = await _pickers.platforms(
      project.platforms,
      placeholder: 'Release for',
    );
    if (platforms == null) {
      return;
    }
    final flavor = _controller.flavorOf(project);
    final profile = await _pickers.profile(
      _profilesFor(project, flavor),
      placeholder: 'Build',
    );
    if (profile == null) {
      return;
    }

    final next = await _unreleasedVersion(
      project,
      version,
      platforms: platforms,
      flavor: profile.flavor ?? flavor,
    );
    if (next == null) {
      return;
    }
    version = next;

    final flutter = await _window.withProgress(
      title: 'Shorebird: Finding Flutter',
      task: (_) => _controller.flutterVersions.resolve(project),
    );
    if (flutter.argument == null &&
        !await _dartFits(project, revision: null, forRelease: null)) {
      return;
    }
    final confirmed = await _window.showConfirmDialog(
      [
        'Release $version for ${platforms.map(platformName).join(' and ')}?',
        _buildLine(profile),
        'Builds with ${flutter.label}.',
        'Shorebird builds the app and uploads the release. Ship the build it '
            'makes to the stores: patches only reach that build.',
        if (platforms.contains('ios'))
          'Distributing from Xcode? Uncheck "Manage Version and Build '
              'Number", or patches won\'t find this release.',
      ].join('\n\n'),
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    final result = await _controller.runner.run(
      project,
      title: 'Shorebird: Releasing $version',
      arguments: [
        'release',
        '--platforms',
        platforms.join(','),
        ...profile.arguments,
        if (flutter.argument case final argument?) ...[
          '--flutter-version',
          argument,
        ],
      ],
    );
    _controller.releases.forget(project);

    switch (result) {
      case ShorebirdSuccess(:final data):
        final released = ShorebirdRelease.listFrom(data).firstOrNull;
        final releasedVersion = released?.version ?? version;
        await _controller.keepReleases(
          project,
          [if (released != null) released],
        );
        final appId = project.yaml.appIdFor(profile.flavor);
        if (appId == null) {
          break;
        }
        await _controller.patchability.baselineFromFiles(
          project,
          appId: appId,
          version: releasedVersion,
          source: BaselineSource.lumideRelease,
          profile: profile,
          flutterVersion: released?.flutterVersion,
        );
        await _say(
          'Release $releasedVersion is on Shorebird. Ship its build to the '
          'stores.',
        );
      case final ShorebirdFailure failure:
        await _sayFailure('The release failed.', failure, build: true);
    }
  }

  /// `shorebird patch` for a release, built like the release was, to a
  /// track; offers to leave out what Shorebird says a patch can't ship.
  Future<void> patch() async {
    final target = await _pickTarget(placeholder: 'Patch release');
    if (target == null) {
      return;
    }
    final (:project, :release, :platforms, :profile, :changes) = target;

    final tracks = await _window.withProgress(
      title: 'Shorebird: Loading tracks',
      task: (_) => _controller.patches.tracks(project, flavor: profile.flavor),
    );
    final track = await _pickers.track(
      tracks,
      placeholder: 'Publish the patch to',
    );
    if (track == null) {
      return;
    }
    var rollout = 100;
    if (track != 'staging' &&
        isAtLeast(_controller.releases.cliVersion, rolloutCliVersion)) {
      final picked = await _pickers.rollout();
      if (picked == null) {
        return;
      }
      rollout = picked;
    }

    final releaseChanges =
        changes.where((change) => change.kind.needsRelease).toList();
    final confirmed = await _window.showConfirmDialog(
      [
        'Patch release ${release.version} for '
            '${platforms.map(platformName).join(' and ')}, to $track'
            '${switch (rollout) {
          100 => '',
          _ => ' for $rollout% of devices',
        }}?',
        _buildLine(profile),
        if (releaseChanges.isNotEmpty)
          '${releaseChanges.length} native change(s) since the release may '
              'not ship in a patch: '
              '${releaseChanges.take(3).map((change) => change.label).join(', ')}'
              '${switch (releaseChanges.length > 3) {
            true => ', …',
            false => '',
          }}. ${_nativeChangesLine(platforms)}',
      ].join('\n\n'),
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    final arguments = [
      'patch',
      '--platforms',
      platforms.join(','),
      '--release-version',
      release.version,
      '--track',
      track,
      if (rollout < 100) ...['--rollout', '$rollout'],
      ...profile.arguments,
    ];
    var result = await _controller.runner.run(
      project,
      title: 'Shorebird: Patching ${release.version}',
      arguments: arguments,
    );
    var leftOut = false;
    if (result case final ShorebirdFailure failure
        when failure.allowFlags.isNotEmpty) {
      leftOut = true;
      final anyway = await _window.showConfirmDialog(
        '${failure.message}\n\nPatch anyway? The patch leaves these changes '
        'out, and the app keeps the released ones until the next release.',
        title: pluginName,
      );
      if (!anyway) {
        return;
      }
      result = await _controller.runner.run(
        project,
        title: 'Shorebird: Patching ${release.version}',
        arguments: [...arguments, ...failure.allowFlags],
      );
    }
    _controller.releases.forget(project);

    switch (result) {
      case final ShorebirdSuccess success:
        final data = success.data;
        await _controller.store.setFlag(project.root, flagPatched);
        if (!leftOut) {
          await _adopt(
            project,
            release,
            profile,
            platforms: [
              for (final platform in platforms)
                if (NativeCheck.of(success, platform) == NativeCheck.same)
                  platform,
            ],
          );
        }
        final numbers = {
          for (final patch in switch (data['patches']) {
            final List patches => patches,
            _ => const [],
          })
            if (patch case {'patch_number': final int number}) number,
        };
        final which = switch (numbers.length) {
          1 => 'Patch ${numbers.single}',
          _ => 'The patch',
        };
        _controller.patches.forget(project);
        await _controller.store.setStagedPatch(
          project.root,
          switch ((track, numbers.length)) {
            ('stable', _) || (_, 0) => null,
            _ => (
                release: release.version,
                number: numbers.first,
                track: track
              ),
          },
        );
        await _say(
          switch (track) {
            'staging' => '$which for ${release.version} is on staging. Try '
                'it: Shorebird: Preview Release.',
            _ => '$which for ${release.version} is on $track. Devices get '
                'it at their next start.',
          },
        );
      case final ShorebirdFailure failure:
        await _sayFailure('The patch failed.', failure, build: true);
    }
  }

  /// Takes [project]'s files as what [release] was built from, after a
  /// patch or a check that left nothing out: the native ones of
  /// [platforms], whose builds Shorebird found the same.
  Future<void> _adopt(
    ShorebirdProject project,
    ShorebirdRelease release,
    BuildProfile profile, {
    required List<String> platforms,
  }) async {
    final appId = project.yaml.appIdFor(profile.flavor);
    if (appId == null) {
      return;
    }
    await _controller.patchability.adoptFiles(
      project,
      appId: appId,
      version: release.version,
      platforms: platforms,
      everyPlatform: release.platforms.every(platforms.contains),
    );
  }

  /// What Shorebird does with native changes in a patch for [platforms].
  String _nativeChangesLine(List<String> platforms) {
    final warned = [
      for (final platform in platforms)
        if (NativeCheck.onlyWarns(platform, _controller.releases.cliVersion))
          platformName(platform),
    ].join(' and ');
    return switch (warned) {
      '' => 'Shorebird compares the builds, and stops the patch if they '
          'changed.',
      _ => 'On $warned, Shorebird may not stop the patch for them. It then '
          'goes out without them, and can crash if your Dart code needs '
          'them. Shorebird: Check Patch says whether the build changed.',
    };
  }

  /// `shorebird patch --dry-run` per platform: Shorebird's own checks, the
  /// native code a patch would leave out, and how much code an iOS patch
  /// shares with the release, without publishing.
  Future<void> checkPatch() async {
    final target = await _pickTarget(placeholder: 'Check a patch for release');
    if (target == null) {
      return;
    }
    final (:project, :release, :platforms, :profile, changes: _) = target;

    final lines = <String>[];
    final same = <String>[];
    var ok = true;
    for (final platform in platforms) {
      final result = await _controller.runner.run(
        project,
        title: 'Shorebird: Checking a ${platformName(platform)} patch',
        arguments: [
          'patch',
          '--platforms',
          platform,
          '--release-version',
          release.version,
          '--dry-run',
          ...profile.arguments,
        ],
      );
      switch (result) {
        case final ShorebirdSuccess success:
          final native = NativeCheck.of(success, platform);
          switch (native) {
            case NativeCheck.same:
              same.add(platform);
            case NativeCheck.changed:
              ok = false;
            case NativeCheck.unknown:
              break;
          }
          lines.add(
            [
              '${platformName(platform)}: ${_nativeCheckLine(native, success)}',
              if (success.data['link_percentage'] case final num percent)
                'It shares ${percent.toStringAsFixed(1)}% of its code with '
                    'the release${switch (percent < 90) {
                  true => ', so parts of it run slower',
                  false => '',
                }}.',
            ].join(' '),
          );
        case ShorebirdFailure(code: 'cancelled'):
          return;
        case final ShorebirdFailure failure:
          ok = false;
          lines.add(
            '${platformName(platform)}: '
            '${_controller.runner.lastCause ?? failure.fullMessage}',
          );
      }
    }
    if (ok) {
      await _adopt(project, release, profile, platforms: same);
    }
    await _say(
      lines.join('\n\n'),
      type: switch (ok) {
        true => MessageType.info,
        false => MessageType.warning,
      },
    );
  }

  /// What a dry run that passed, [result], says about a patch.
  static String _nativeCheckLine(NativeCheck native, ShorebirdSuccess result) {
    switch (native) {
      case NativeCheck.same:
        return 'nothing blocks a patch.';
      case NativeCheck.unknown:
        return "nothing blocks a patch, but this Shorebird doesn't say "
            'whether native code changed. $skippedNativeCliVersion or later '
            'does: run Shorebird: Update.';
      case NativeCheck.changed:
        final files = NativeCheck.skippedFiles(result);
        return 'native code changed since the release, and a patch goes out '
            'without it: ${files.take(3).join(', ')}'
            '${switch (files.length > 3) {
          true => ', …',
          false => '',
        }}. If your Dart code needs it, release a new version.';
    }
  }

  /// The project, release, platforms and build a patch is for, and what
  /// changed since that release.
  Future<
      ({
        ShorebirdProject project,
        ShorebirdRelease release,
        List<String> platforms,
        BuildProfile profile,
        List<FingerprintChange> changes,
      })?> _pickTarget({required String placeholder}) async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return null;
    }

    final flavor = _controller.flavorOf(project);
    final appId = project.yaml.appIdFor(flavor);
    final (releases, failure) = await _window.withProgress(
      title: 'Shorebird: Loading releases',
      task: (_) => _controller.releases.list(project, flavor: flavor),
    );
    if (failure != null) {
      await _sayFailure("Couldn't load the releases.", failure);
      return null;
    }
    if (releases == null || releases.isEmpty) {
      await _say(
        'No releases yet for ${project.name}. Release it first with '
        'Shorebird: Release.',
        type: MessageType.warning,
      );
      return null;
    }

    final active = switch (appId) {
      final appId? => _controller.store.active(project.root, appId),
      null => null,
    };
    final release = await _pickers.release(
      releases,
      placeholder: placeholder,
      preferred: active?.version,
      notes: {
        if (active case final baseline?)
          baseline.version: switch (
              _controller.patchability.of(project).needsRelease) {
            true => 'Native changes since this release need a new release',
            false => 'Nothing native changed since this release',
          },
      },
    );
    if (release == null) {
      return null;
    }

    final platforms = await _pickers.platforms(
      switch (release.activePlatforms) {
        final active when active.isNotEmpty =>
          release.platforms.where(active.contains).toList(),
        _ => release.platforms,
      },
      placeholder: 'Platform',
    );
    if (platforms == null) {
      return null;
    }

    final baseline = switch (appId) {
      final appId? =>
        _controller.store.find(project.root, appId, release.version),
      null => null,
    };
    final profile = baseline?.profile ??
        await _pickers.profile(
          _profilesFor(project, flavor),
          placeholder: 'Build it like release ${release.version} was',
        );
    if (profile == null) {
      return null;
    }

    if (!await _dartFits(
      project,
      revision: release.flutterRevision,
      forRelease: release.version,
    )) {
      return null;
    }

    final changes = switch (baseline) {
      final baseline? =>
        (await (await _controller.patchability.readerFor(project)).read())
            .changesSince(baseline.fingerprint),
      null => const <FingerprintChange>[],
    };
    return (
      project: project,
      release: release,
      platforms: platforms,
      profile: profile,
      changes: changes,
    );
  }

  /// Run configurations for [flavor]'s app, with [flavor] filled in.
  List<BuildProfile> _profilesFor(ShorebirdProject project, String? flavor) => [
        for (final profile in project.profiles())
          if (profile.flavor == null || profile.flavor == flavor)
            profile.withFlavor(flavor),
      ];

  static String _buildLine(BuildProfile profile) => switch (profile.summary) {
        '' => 'Build: ${profile.name} (lib/main.dart).',
        final summary => 'Build: ${profile.name} ($summary).',
      };

  Future<void> _say(String message, {MessageType type = MessageType.info}) =>
      _controller.notices.say(message, type: type);

  /// [version], or when it is already released for one of [platforms], the
  /// next version, once the user agrees to write it to pubspec.yaml. Null to
  /// stop.
  Future<String?> _unreleasedVersion(
    ShorebirdProject project,
    String version, {
    required List<String> platforms,
    required String? flavor,
  }) async {
    final (releases, _) = await _window.withProgress(
      title: 'Shorebird: Loading releases',
      task: (_) => _controller.releases.list(
        project,
        flavor: flavor,
        refresh: true,
      ),
    );
    final known = releases ?? const <ShorebirdRelease>[];
    final taken = ReleasesService.takenPlatforms(known, version, platforms);
    if (taken.isEmpty) {
      return version;
    }

    final next = ReleasesService.nextFreeVersion(known, version, platforms);
    final source = io.File(project.pubspecPath).readAsStringSync();
    final bumped = switch (next) {
      final next? => project.pubspec.withVersion(source, next),
      null => null,
    };
    if (next == null || bumped == null) {
      await _say(
        '$version is already released for '
        '${taken.map(platformName).join(' and ')}. Raise it in pubspec.yaml.',
        type: MessageType.warning,
      );
      return null;
    }
    final bump = await _window.showConfirmDialog(
      '$version is already released for '
      '${taken.map(platformName).join(' and ')}, and a version is released '
      'once.\n\nRelease $next instead? It goes into pubspec.yaml.',
      title: pluginName,
    );
    if (!bump) {
      return null;
    }
    io.File(project.pubspecPath).writeAsStringSync(bumped);
    project.reload();
    return next;
  }

  /// Whether [project]'s Dart constraint allows the Dart of the Flutter
  /// Shorebird builds with: Flutter [revision] for a patch to release
  /// [forRelease], else Shorebird's default. When it doesn't, the build
  /// would fail in `pub get` after downloads: says so, and offers to lower
  /// the constraint.
  Future<bool> _dartFits(
    ShorebirdProject project, {
    required String? revision,
    required String? forRelease,
  }) async {
    final executable = _controller.cli.executable;
    if (executable == null) {
      return true;
    }
    final flutter = ShorebirdFlutter.resolve(executable, revision: revision);
    final pubspec = project.pubspec;
    if (flutter == null || pubspec.allowsDart(flutter.dart)) {
      return true;
    }

    final which = switch (forRelease) {
      final version? => 'Release $version was built with Flutter '
          '${flutter.flutter} (Dart ${flutter.dart}), and its patches are too',
      null => "Shorebird's newest Flutter is ${flutter.flutter} "
          '(Dart ${flutter.dart})',
    };
    final lower = await _window.showConfirmDialog(
      '$which, but pubspec.yaml asks for Dart ${pubspec.dartConstraint}, '
      'so the build would fail.\n\n'
      'Lower it to the Dart Shorebird has? Your code must not use newer Dart '
      'features.',
      title: pluginName,
    );
    if (!lower) {
      return false;
    }

    final file = io.File(project.pubspecPath);
    final lowered = pubspec.withDartFloor(
      file.readAsStringSync(),
      flutter.dart,
    );
    if (lowered == null) {
      return false;
    }
    file.writeAsStringSync(lowered);
    project.reload();
    return true;
  }

  /// Says [what] failed; for a [build], with the line of its output that
  /// says why.
  Future<void> _sayFailure(
    String what,
    ShorebirdFailure failure, {
    bool build = false,
  }) async {
    if (failure.code == 'cancelled') {
      return;
    }
    final cause = switch (build) {
      true => _controller.runner.lastCause,
      false => null,
    };
    if (cause == null) {
      await _say('$what ${failure.fullMessage}', type: MessageType.error);
      return;
    }

    await _controller.notices.ask(
      "$what\n\n$cause\n\nShow Shorebird's output?",
      () async {
        final output = await _controller.runner.output();
        await output.show();
      },
    );
  }
}
