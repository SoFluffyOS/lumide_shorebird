import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint.dart';
import 'package:lumide_shorebird/src/flows/click.dart';
import 'package:lumide_shorebird/src/flows/pickers.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/releases_service.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';
import 'package:path/path.dart' as p;

/// Preview, Compare with Release, Show Changes, flavors, and the commands
/// that run in a terminal.
class ProjectFlows {
  ProjectFlows(this._controller)
      : _pickers = Pickers(_controller.context.window);

  final ShorebirdController _controller;
  final Pickers _pickers;

  LumideWindow get _window => _controller.context.window;

  /// `shorebird preview` in a terminal: installs a release, with a track's
  /// patch, on a device it asks for, and streams the app's logs.
  Future<void> preview() async {
    final project = await _controller.pickProject();
    if (project == null || !await _controller.ensureReady()) {
      return;
    }

    final flavor = _controller.flavorOf(project);
    final releases = await _releases(project, flavor);
    if (releases == null) {
      return;
    }
    final release = await _pickers.release(
      releases,
      placeholder: 'Preview release',
    );
    if (release == null) {
      return;
    }
    final platforms = await _pickers.platforms(
      release.platforms.where(_canPreviewHere).toList(),
      placeholder: 'Preview on',
      together: false,
    );
    if (platforms == null) {
      await _say(
        'None of ${release.version}\'s platforms can be previewed on this '
        'computer.',
        type: MessageType.warning,
      );
      return;
    }
    if (platforms.single == 'ios') {
      final ready = await _window.showConfirmDialog(
        'Preview on iOS needs a real iPhone or iPad, plugged in or on the '
        'same network, and a release signed for development or ad hoc that '
        'includes it. The Simulator never gets patches.\n\nContinue?',
        title: pluginName,
      );
      if (!ready) {
        return;
      }
    }
    final tracks = await _window.withProgress(
      title: 'Shorebird: Loading tracks',
      task: (_) => _controller.patches.tracks(project, flavor: flavor),
    );
    final staged = switch (_controller.store.stagedPatch(project.root)) {
      final staged? when staged.release == release.version => staged,
      _ => null,
    };
    final track = await _pickers.track(
      tracks,
      placeholder: 'With the patch on',
      preferred: staged?.track,
      notes: {
        if (staged != null) staged.track: 'Patch ${staged.number}',
      },
    );
    if (track == null) {
      return;
    }

    await _controller.terminal.run(
      name: 'Shorebird Preview',
      executable: _controller.cli.executable ?? 'shorebird',
      arguments: [
        'preview',
        '--release-version',
        release.version,
        '--platform',
        platforms.single,
        '--track',
        track,
        if (flavor != null) ...['--flavor', flavor],
      ],
      workingDirectory: project.root,
      environment: _controller.cli.environment,
    );
  }

  static bool _canPreviewHere(String platform) => switch (platform) {
        'android' => true,
        'ios' || 'macos' => io.Platform.isMacOS,
        'linux' => io.Platform.isLinux,
        'windows' => io.Platform.isWindows,
        _ => false,
      };

  /// Picks the release to compare the code with, and what it was built
  /// from: a tag, a commit, or the code as it is now.
  Future<void> compareWithRelease() async {
    final project = await _controller.pickProject();
    if (project == null) {
      return;
    }
    final flavor = _controller.flavorOf(project);
    final appId = project.yaml.appIdFor(flavor);
    if (appId == null) {
      await _say(
        'shorebird.yaml has no app_id yet. Run Shorebird: Init first.',
        type: MessageType.warning,
      );
      return;
    }

    final version = await _pickVersion(project, flavor);
    if (version == null) {
      return;
    }

    final git = await _controller.patchability.gitFor(project);
    final tag = switch (git) {
      final git? => await ReleasesService.findTag(git, version, flavor: flavor),
      null => null,
    };
    final picked = await _window.showQuickPick(
      [
        if (tag != null)
          QuickPickItem(
            label: tag,
            description: 'Tag',
            tooltip: 'The tag for release $version.',
            icon: 'tag',
            payload: tag,
          ),
        if (git != null)
          const QuickPickItem(
            label: 'Another tag or commit…',
            icon: 'git-compare',
            payload: '',
          ),
        QuickPickItem(
          label: 'The code as it is now',
          tooltip: 'Release $version shipped this code.',
          icon: 'check',
          payload: _now,
        ),
      ],
      placeholder: 'Release $version was built from',
      position: clickPosition,
    );

    final Baseline baseline;
    switch (picked?.payload) {
      case _now:
        baseline = await _controller.patchability.baselineFromFiles(
          project,
          appId: appId,
          version: version,
          source: BaselineSource.workingTree,
        );
      case final String ref:
        final chosen = switch (ref) {
          '' => (await _window.showInputBox(
              prompt: 'Tag or commit release $version was built from',
              title: pluginName,
            ))
                ?.trim(),
          _ => ref,
        };
        if (chosen == null || chosen.isEmpty) {
          return;
        }
        final fromRef = await _controller.patchability.baselineFromRef(
          project,
          appId: appId,
          version: version,
          ref: chosen,
        );
        if (fromRef == null) {
          await _say(
            "Git can't read $chosen in this repository.",
            type: MessageType.error,
          );
          return;
        }
        baseline = fromRef;
      default:
        return;
    }

    final patchability = _controller.patchability.of(project);
    await _say(
      switch (patchability.releaseChanges.length) {
        0 => 'A patch can ship this code, compared with ${baseline.label}.',
        1 => '1 change needs a release. It is in Problems.',
        final count => '$count changes need a release. They are in Problems.',
      },
    );
  }

  static const _now = '\u0000now';

  Future<String?> _pickVersion(ShorebirdProject project, String? flavor) async {
    if (_controller.account != null && _controller.cli.executable != null) {
      final (releases, _) = await _window.withProgress(
        title: 'Shorebird: Loading releases',
        task: (_) => _controller.releases.list(project, flavor: flavor),
      );
      if (releases != null && releases.isNotEmpty) {
        return (await _pickers.release(
          releases,
          placeholder: 'Compare the code with release',
        ))
            ?.version;
      }
    }

    final typed = await _window.showInputBox(
      prompt: 'Release version, such as 1.2.0+5',
      value: project.pubspec.version,
      title: pluginName,
    );
    return switch (typed?.trim()) {
      final version? when version.isNotEmpty => version,
      _ => null,
    };
  }

  /// What changed since the release, to open.
  Future<void> showChanges() async {
    final project = await _controller.pickProject();
    if (project == null) {
      return;
    }
    final patchability = _controller.patchability.of(project);
    final baseline = patchability.baseline;
    if (baseline == null) {
      await _say(
        'No release to compare with yet. Release, or pick one with '
        'Shorebird: Compare with Release.',
      );
      return;
    }
    if (patchability.changes.isEmpty) {
      await _say(
          'Nothing a patch cares about changed since ${baseline.label}.');
      return;
    }

    final picked = await _window.showQuickPick(
      [
        for (final change in patchability.changes)
          QuickPickItem(
            label: change.label,
            description: switch (change.kind) {
              ChangeKind.native => 'Native',
              ChangeKind.plugin => 'Plugin',
              ChangeKind.asset => 'Asset',
            },
            tooltip: switch (change.kind) {
              ChangeKind.native => "A patch can't ship native code.",
              ChangeKind.plugin =>
                "A patch can't ship a plugin with native code.",
              ChangeKind.asset =>
                patchability.leftOutNote(change) ?? 'A patch ships it.',
            },
            icon: switch (change.kind) {
              ChangeKind.asset => 'file-diff',
              _ => 'triangle-alert',
            },
            payload: switch (change.kind) {
              ChangeKind.plugin => project.pubspecPath,
              _ when change.type == ChangeType.removed => null,
              _ => p.join(project.root, change.name),
            },
          ),
      ],
      placeholder: 'Changes since ${baseline.label} (${baseline.origin})',
      position: clickPosition,
    );
    if (picked?.payload case final String path) {
      await _controller.context.editor.openDocument(Uri.file(path).toString());
    }
  }

  /// Picks which flavor's app the status bar and commands use.
  Future<void> chooseFlavor() async {
    final project = await _controller.pickProject();
    if (project == null) {
      return;
    }
    final flavors = project.yaml.flavors;
    if (flavors.isEmpty) {
      await _say('shorebird.yaml has no flavors.');
      return;
    }

    final current = _controller.flavorOf(project);
    final picked = await _window.showQuickPick(
      [
        QuickPickItem(
          label: 'No flavor',
          tooltip: project.yaml.appId,
          picked: current == null,
          payload: '',
        ),
        for (final MapEntry(key: flavor, value: appId) in flavors.entries)
          QuickPickItem(
            label: flavor,
            tooltip: appId,
            picked: flavor == current,
            payload: flavor,
          ),
      ],
      placeholder: 'Flavor',
      position: clickPosition,
    );
    if (picked?.payload case final String flavor) {
      await _controller.store.setFlavor(
        project.root,
        switch (flavor) {
          '' => null,
          _ => flavor,
        },
      );
      await _controller.refresh(project);
      await _controller.updateStatus();
    }
  }

  Future<void> doctor() async {
    final project = await _controller.pickProject();
    if (project == null) {
      return;
    }
    await _window.withProgress(
      title: 'Shorebird: Doctor',
      task: (_) => _controller.runDoctor(project),
    );
  }

  Future<void> doctorFix() async {
    final project = await _controller.pickProject();
    if (project == null ||
        !await _controller.ensureReady(needsAccount: false)) {
      return;
    }
    await _terminal(project, 'Shorebird', ['doctor', '--fix']);
  }

  Future<void> logOut() async {
    if (!await _controller.ensureReady(needsAccount: false)) {
      return;
    }
    final result = await _controller.cli.run(
      ['logout'],
      workingDirectory: _controller.active?.root ?? io.Directory.current.path,
    );
    await _controller.refreshAccount();
    if (result case final ShorebirdFailure failure) {
      await _say(failure.fullMessage, type: MessageType.error);
      return;
    }
    await _say('Signed out of Shorebird.');
  }

  Future<void> openConsole() async {
    final project = _controller.active;
    final appId = switch (project) {
      final project? => _controller.appIdOf(project),
      null => null,
    };
    await _window.openUrl(switch (appId) {
      final appId? => '$consoleUrl/apps/$appId',
      null => consoleUrl,
    });
  }

  /// The status bar's menu: what fits the active project now.
  Future<void> menu([Map<String, dynamic>? args]) async {
    final project = _controller.active;
    final installed = _controller.cli.executable != null ||
        await _controller.cli.locate() != null;
    if (!installed ||
        _controller.account == null ||
        !(project?.isInitialized ?? false)) {
      await _controller.context.commands.executeCommand(
        cmdGetStarted,
        clickArgs,
      );
      return;
    }

    final account = _controller.account;
    final flavor = switch (project) {
      final project? => _controller.flavorOf(project),
      null => null,
    };
    final header = [
      project?.name ?? 'Shorebird',
      if (flavor != null) flavor,
    ].join(' · ');

    QuickPickItem item(
      String label,
      String command,
      String icon, {
      String? description,
      String? tooltip,
    }) =>
        QuickPickItem(
          label: label,
          description: description,
          tooltip: tooltip,
          icon: icon,
          payload: command,
        );
    const separator = QuickPickItem(label: '', isSeparator: true);

    final next = switch (project) {
      final project? => _nextSetupStep(project),
      null => null,
    };
    final staged = switch (project) {
      final project? => _controller.store.stagedPatch(project.root),
      null => null,
    };
    final items = [
      QuickPickItem(label: header, enabled: false),
      separator,
      if (next != null) ...[
        item(next.label, cmdGetStarted, 'play',
            description: 'Next',
            tooltip: 'Get started: step ${next.step} of 5.'),
        separator,
      ],
      if (_controller.updates.available case final update?) ...[
        item('Update Shorebird', cmdUpdate, 'download',
            description: update.latest, tooltip: 'You have ${update.current}.'),
        separator,
      ],
      if (staged != null) ...[
        item('Promote Patch ${staged.number}', cmdPromotePatch,
            'circle-arrow-up',
            description: 'To stable',
            tooltip: 'Moves it from ${staged.track} to stable, for every '
                'device on ${staged.release}.'),
        separator,
      ],
      if (project != null) ...[
        item('Patch…', cmdPatch, 'upload'),
        item('Check Patch…', cmdCheckPatch, 'shield-check',
            tooltip: 'A dry run: Shorebird checks the patch, and publishes '
                'nothing.'),
        item('Preview Release…', cmdPreview, 'smartphone'),
        item('Release…', cmdRelease, 'rocket'),
        separator,
        item('Set Patch Track…', cmdSetPatchTrack, 'route'),
        item('Raise Patch Rollout…', cmdRaisePatchRollout, 'trending-up'),
        item('Roll Back Patch…', cmdRollBackPatch, 'history'),
        separator,
        item('Show Changes', cmdShowChanges, 'file-diff',
            tooltip: 'What changed since the release.'),
        item('Compare with Release…', cmdCompare, 'git-compare'),
        if (project.yaml.flavors.isNotEmpty)
          item('Choose Flavor…', cmdChooseFlavor, 'layers',
              description: flavor ?? 'No flavor'),
        item('Doctor', cmdDoctor, 'stethoscope'),
      ],
      separator,
      switch (account) {
        null => item('Log In', cmdLogin, 'log-in'),
        final account => item('Log Out', cmdLogout, 'log-out',
            tooltip: 'Signed in as ${account.label}.'),
      },
      item('Open Console', cmdOpenConsole, 'external-link'),
      item('Get Started', cmdGetStarted, 'book-open',
          tooltip: 'The setup steps, and how code push works.'),
    ];

    final picked = await _window.showQuickPick(
      items,
      placeholder: 'Shorebird',
      position: clickPosition,
    );
    if (picked?.payload case final String command) {
      await _controller.context.commands.executeCommand(
        command,
        clickArgs,
      );
    }
  }

  /// The Get Started step left once Shorebird is set up: the first
  /// release, then the first patch; null when both are done.
  ({int step, String label})? _nextSetupStep(ShorebirdProject project) {
    final flavor = _controller.flavorOf(project);
    final appId = project.yaml.appIdFor(flavor);
    final released = (appId != null &&
            _controller.store.active(project.root, appId) != null) ||
        (_controller.releases.cached(project, flavor: flavor)?.isNotEmpty ??
            false);
    if (!released) {
      return (step: 4, label: 'First release');
    }
    if (!_controller.store.flag(project.root, flagPatched)) {
      return (step: 5, label: 'First patch');
    }
    return null;
  }

  Future<List<ShorebirdRelease>?> _releases(
    ShorebirdProject project,
    String? flavor,
  ) async {
    final (releases, failure) = await _window.withProgress(
      title: 'Shorebird: Loading releases',
      task: (_) => _controller.releases.list(project, flavor: flavor),
    );
    if (failure != null) {
      await _say(
        "Couldn't load the releases. ${failure.fullMessage}",
        type: MessageType.error,
      );
      return null;
    }
    if (releases == null || releases.isEmpty) {
      await _say(
        'No releases yet for ${project.name}.',
        type: MessageType.warning,
      );
      return null;
    }
    return releases;
  }

  Future<void> _terminal(
    ShorebirdProject project,
    String name,
    List<String> arguments,
  ) =>
      _controller.terminal.run(
        name: name,
        executable: _controller.cli.executable ?? 'shorebird',
        arguments: arguments,
        workingDirectory: project.root,
        environment: _controller.cli.environment,
      );

  Future<void> _say(String message, {MessageType type = MessageType.info}) =>
      _controller.notices.say(message, type: type);
}
