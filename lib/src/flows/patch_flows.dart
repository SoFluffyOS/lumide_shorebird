import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_patch.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/flows/pickers.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';

/// A patch and the release it patches.
typedef PickedPatch = ({ShorebirdRelease release, ShorebirdPatch patch});

/// Moving a patch to another track, promoting it to stable, raising its
/// rollout, and rolling it back or forward.
class PatchFlows {
  PatchFlows(this._controller) : _pickers = Pickers(_controller.context.window);

  final ShorebirdController _controller;
  final Pickers _pickers;

  LumideWindow get _window => _controller.context.window;

  /// Moves a patch to a track it asks for, making the track if it's new.
  Future<void> setTrack() => _setTrack(target: null);

  /// Moves the patch last published to another track to stable; asks
  /// which patch when there is none.
  Future<void> promote() => _setTrack(target: 'stable');

  Future<void> _setTrack({required String? target}) async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return;
    }
    final flavor = _controller.flavorOf(project);

    final picked = await _pickPatch(
      project,
      flavor,
      placeholder: switch (target) {
        final target? => 'Move to $target',
        null => 'Set the track of',
      },
      staged: target == 'stable',
      offer: (patch) => !patch.isRolledBack,
      noneOffered: (version) => "Release $version's patches are all rolled "
          'back.',
    );
    if (picked == null) {
      return;
    }
    final (:release, :patch) = picked;
    final name = 'Patch ${patch.number} of ${release.version}';

    final tracks = await _window.withProgress(
      title: 'Shorebird: Loading tracks',
      task: (_) => _controller.patches.tracks(project, flavor: flavor),
    );
    final track = target ??
        await _pickers.track(
          tracks,
          placeholder: 'Move Patch ${patch.number} to',
          excluded: patch.track,
        );
    if (track == null) {
      return;
    }
    if (track == patch.track) {
      await _say('$name is already on $track.');
      return;
    }

    var rollout = 100;
    if (track != 'staging' &&
        isAtLeast(_controller.releases.cliVersion, rolloutCliVersion)) {
      final percent = await _pickers.rollout();
      if (percent == null) {
        return;
      }
      rollout = percent;
    }

    final isNew = !tracks.contains(track);
    final devices = switch ((track, rollout)) {
      ('stable', 100) => 'Every device on the release gets it at its next '
          'start.',
      ('stable', _) => '$rollout% of the devices on the release get it at '
          'their next start.',
      _ => 'Only devices you point at $track get it.',
    };
    final confirmed = await _window.showConfirmDialog(
      [
        'Move $name from ${patch.track} to $track?',
        devices,
        if (patch.track == 'stable')
          'Devices that already have it keep it. To take it back from them, '
              'roll it back instead.',
        if (isNew) 'The $track track is new: Shorebird makes it first.',
      ].join('\n\n'),
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    if (isNew && !await _createTrack(project, track, flavor: flavor)) {
      return;
    }
    final result = await _controller.runner.run(
      project,
      title: 'Shorebird: Moving Patch ${patch.number} to $track',
      arguments: [
        'patches',
        'set-track',
        '--release-version',
        release.version,
        '--patch-number',
        '${patch.number}',
        '--track',
        track,
        if (rollout < 100) ...['--rollout', '$rollout'],
        if (flavor != null) ...['--flavor', flavor],
      ],
      build: false,
    );
    switch (result) {
      case ShorebirdSuccess():
        await _updateStaged(project, release, patch, track: track);
        await _say('$name is on $track.');
      case final ShorebirdFailure failure:
        await _sayFailure("Couldn't move $name.", failure);
    }
  }

  /// Raises the share of its track's devices a patch reaches. A rollout only
  /// goes up: to stop one, roll the patch back.
  Future<void> raiseRollout() async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return;
    }
    final flavor = _controller.flavorOf(project);

    final picked = await _pickPatch(
      project,
      flavor,
      placeholder: 'Raise the rollout of',
      staged: false,
      needs: (feature: 'Rollouts', version: rolloutCliVersion),
      offer: (patch) => patch.isRollingOut,
      noneOffered: (version) => 'No patch of $version is rolling out to part '
          'of its track.',
    );
    if (picked == null) {
      return;
    }
    final (:release, :patch) = picked;
    final name = 'Patch ${patch.number} of ${release.version}';

    final percent = await _pickers.rollout(above: patch.rolloutPercentage);
    if (percent == null) {
      return;
    }
    final reach = switch (percent) {
      100 => 'every device on ${patch.track}',
      _ => '$percent% of the devices on ${patch.track}',
    };
    final confirmed = await _window.showConfirmDialog(
      'Raise $name from ${patch.rolloutLabel} to $percent%?\n\n'
      'At their next start, $reach get it. A rollout only goes up: to stop '
      'it, roll the patch back.',
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    final result = await _controller.runner.run(
      project,
      title: 'Shorebird: Rolling out Patch ${patch.number} to $percent%',
      arguments: [
        'patches',
        'rollout',
        '--release-version',
        release.version,
        '--patch-number',
        '${patch.number}',
        '--percentage',
        '$percent',
        if (flavor != null) ...['--flavor', flavor],
      ],
      build: false,
    );
    switch (result) {
      case ShorebirdSuccess():
        await _say('$name reaches $reach.');
      case final ShorebirdFailure failure:
        await _sayFailure("Couldn't raise the rollout of $name.", failure);
    }
  }

  /// Rolls a patch back, so devices go back to the patch before it, or rolls
  /// a rolled-back one forward again.
  Future<void> rollBack() async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return;
    }
    final flavor = _controller.flavorOf(project);

    final picked = await _pickPatch(
      project,
      flavor,
      placeholder: 'Roll back',
      staged: false,
      needs: (feature: 'Rolling back', version: rollbackCliVersion),
      offer: (_) => true,
      noneOffered: (version) => 'Release $version has no patches yet.',
    );
    if (picked == null) {
      return;
    }
    final (:release, :patch) = picked;
    final name = 'Patch ${patch.number} of ${release.version}';

    final forward = patch.isRolledBack;
    final confirmed = await _window.showConfirmDialog(
      switch (forward) {
        true => '$name is rolled back. Roll it forward?\n\nDevices on '
            '${patch.track} get it again at their next start.',
        false => 'Roll back $name on ${patch.track}?\n\nAt their next start, '
            'devices go back to the patch before it, or to the release. You '
            'can roll it forward later.',
      },
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    final verb = switch (forward) {
      true => 'rollforward',
      false => 'rollback',
    };
    final result = await _controller.runner.run(
      project,
      title: switch (forward) {
        true => 'Shorebird: Rolling $name forward',
        false => 'Shorebird: Rolling back $name',
      },
      arguments: [
        'patches',
        verb,
        '--release-version',
        release.version,
        '--patch-number',
        '${patch.number}',
        if (flavor != null) ...['--flavor', flavor],
      ],
      build: false,
    );
    switch (result) {
      case ShorebirdSuccess():
        if (!forward) {
          await _updateStaged(project, release, patch, track: null);
        }
        await _say(switch (forward) {
          true => '$name is rolled forward.',
          false => '$name is rolled back.',
        });
      case final ShorebirdFailure failure:
        await _sayFailure(
          switch (forward) {
            true => "Couldn't roll $name forward.",
            false => "Couldn't roll back $name.",
          },
          failure,
        );
    }
  }

  /// A release and one of the patches it would [offer]: the staged one when
  /// [staged] and it is still there, else picked. Says [noneOffered] when
  /// the release has patches but none to offer. Offers to update Shorebird
  /// instead when it is older than the version a feature [needs].
  Future<PickedPatch?> _pickPatch(
    ShorebirdProject project,
    String? flavor, {
    required String placeholder,
    required bool staged,
    ({String feature, String version})? needs,
    required bool Function(ShorebirdPatch patch) offer,
    required String Function(String version) noneOffered,
  }) async {
    final (releases, failure) = await _window.withProgress(
      title: 'Shorebird: Loading releases',
      task: (_) => _controller.releases.list(
        project,
        flavor: flavor,
        refresh: true,
      ),
    );
    if (failure != null) {
      await _sayFailure("Couldn't load the releases.", failure);
      return null;
    }
    if (needs case (:final feature, :final version)
        when !isAtLeast(_controller.releases.cliVersion, version)) {
      await _controller.notices.ask(
        '$feature needs Shorebird $version or later, and you have '
        '${_controller.releases.cliVersion ?? 'an older one'}. Update '
        'Shorebird now?',
        () => _controller.context.commands.executeCommand(cmdUpdate),
      );
      return null;
    }
    if (releases == null || releases.isEmpty) {
      await _say('No releases yet for ${project.name}.');
      return null;
    }

    final stagedPatch = switch (staged) {
      true => _controller.store.stagedPatch(project.root),
      false => null,
    };
    final release = switch (stagedPatch) {
          final stagedPatch? => releases
              .where((release) => release.version == stagedPatch.release)
              .firstOrNull,
          null => null,
        } ??
        await _pickers.release(releases, placeholder: placeholder);
    if (release == null) {
      return null;
    }

    final (patches, patchesFailure) = await _window.withProgress(
      title: 'Shorebird: Loading patches',
      task: (_) => _controller.patches.list(
        project,
        release.version,
        flavor: flavor,
      ),
    );
    if (patchesFailure != null) {
      await _sayFailure("Couldn't load the patches.", patchesFailure);
      return null;
    }
    final offered = [
      for (final patch in patches ?? const <ShorebirdPatch>[])
        if (offer(patch)) patch,
    ];
    if (offered.isEmpty) {
      await _say(switch (patches?.isEmpty ?? true) {
        true => 'Release ${release.version} has no patches yet.',
        false => noneOffered(release.version),
      });
      return null;
    }

    final known = switch (stagedPatch) {
      final stagedPatch? when stagedPatch.release == release.version => offered
          .where(
            (patch) =>
                patch.number == stagedPatch.number && patch.track != 'stable',
          )
          .firstOrNull,
      _ => null,
    };
    final patch = known ??
        await _pickers.patch(
          offered,
          placeholder: '$placeholder · ${release.version}',
        );
    if (patch == null) {
      return null;
    }
    return (release: release, patch: patch);
  }

  Future<bool> _createTrack(
    ShorebirdProject project,
    String track, {
    required String? flavor,
  }) async {
    final result = await _window.withProgress(
      title: 'Shorebird: Making the $track track',
      task: (_) => _controller.cli.run(
        [
          'channels',
          'create',
          '--name',
          track,
          if (flavor != null) ...['--flavor', flavor],
        ],
        workingDirectory: project.root,
      ),
    );
    _controller.patches.forget(project);
    if (result case final ShorebirdFailure failure) {
      await _sayFailure("Couldn't make the $track track.", failure);
      return false;
    }
    return true;
  }

  /// Keeps the patch to offer promoting in step: moved to [track], or gone
  /// once it is on stable or rolled back.
  Future<void> _updateStaged(
    ShorebirdProject project,
    ShorebirdRelease release,
    ShorebirdPatch patch, {
    required String? track,
  }) async {
    final staged = _controller.store.stagedPatch(project.root);
    final isStaged = staged != null &&
        staged.release == release.version &&
        staged.number == patch.number;
    final stagedTrack = switch (track) {
      final track? when track != 'stable' => track,
      _ => null,
    };
    if (!isStaged && stagedTrack == null) {
      return;
    }
    await _controller.store.setStagedPatch(
      project.root,
      switch (stagedTrack) {
        final track? => (
            release: release.version,
            number: patch.number,
            track: track,
          ),
        null => null,
      },
    );
  }

  Future<void> _say(String message, {MessageType type = MessageType.info}) =>
      _controller.notices.say(message, type: type);

  Future<void> _sayFailure(String what, ShorebirdFailure failure) async {
    if (failure.code == 'cancelled') {
      return;
    }
    await _say('$what ${failure.fullMessage}', type: MessageType.error);
  }
}
