import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/flows/click.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/terminal_runner.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';

/// Getting a newcomer from nothing to a first patch: install, sign in, add
/// Shorebird to the app, release, patch.
class SetupFlows {
  SetupFlows(this._controller);

  final ShorebirdController _controller;
  LumideDisposable? _installWatch;
  LumideDisposable? _updateWatch;

  LumideContext get _context => _controller.context;
  LumideWindow get _window => _context.window;

  /// The Get Started checklist for the active app: each step says whether
  /// it's done, and picking one runs it.
  Future<void> getStarted([Map<String, dynamic>? args]) async {
    _controller.account = ShorebirdAccount.read();
    final installed = _controller.cli.executable != null ||
        await _controller.cli.locate() != null;
    final account = _controller.account;
    final project = _controller.active;
    final initialized = project?.isInitialized ?? false;
    final released = switch (project) {
      final project? when initialized && account != null =>
        await _hasReleases(project),
      _ => false,
    };
    final patched = switch (project) {
      final project? => _controller.store.flag(project.root, flagPatched),
      null => false,
    };

    final steps = [
      (
        done: installed,
        label: 'Install Shorebird',
        tooltip: 'Runs the official installer in a terminal. It needs git '
            'and about 3 GB.',
        command: cmdInstall,
      ),
      (
        done: account != null,
        label: 'Sign in',
        tooltip: switch (account) {
          final account? => 'Signed in as ${account.label}.',
          null => 'Opens your browser. New to Shorebird? Create a free '
              'account there.',
        },
        command: cmdLogin,
      ),
      (
        done: initialized,
        label: 'Add to your app',
        tooltip: 'Creates ${project?.name ?? 'your app'} on Shorebird and '
            'adds shorebird.yaml. Joining a team? Accept its invite first.',
        command: cmdInit,
      ),
      (
        done: released,
        label: 'First release',
        tooltip: 'Builds the app with Shorebird. Ship that build to the '
            'stores: patches only reach it.',
        command: cmdRelease,
      ),
      (
        done: patched,
        label: 'First patch',
        tooltip: 'Change some Dart code, patch to staging, then preview it.',
        command: cmdPatch,
      ),
    ];
    final next = steps.indexWhere((step) => !step.done);

    final picked = await _window.showQuickPick(
      [
        QuickPickItem(
          label: switch (next) {
            -1 => 'All set',
            _ => 'Get started · ${next + 1} of ${steps.length}',
          },
          enabled: false,
        ),
        for (final (index, step) in steps.indexed)
          QuickPickItem(
            label: '${index + 1}. ${step.label}',
            description: switch ((step.done, index == next)) {
              (true, _) => 'Done',
              (false, true) => 'Next',
              _ => null,
            },
            tooltip: step.tooltip,
            icon: switch ((step.done, index == next)) {
              (true, _) => 'check',
              (false, true) => 'play',
              _ => 'circle',
            },
            payload: step.command,
          ),
        const QuickPickItem(label: '', isSeparator: true),
        const QuickPickItem(
          label: 'In-app updates',
          tooltip: 'Optional: adds shorebird_code_push, to show an update '
              'prompt in your app.',
          icon: 'package-plus',
          payload: cmdAddUpdater,
        ),
        const QuickPickItem(
          label: 'How code push works',
          tooltip: 'Releases, patches, and what a patch can change.',
          icon: 'book-open',
          payload: _explain,
        ),
        const QuickPickItem(
          label: 'Shorebird docs',
          icon: 'external-link',
          payload: _docs,
        ),
        if (project != null && !initialized)
          const QuickPickItem(
            label: 'Not for this app',
            tooltip: 'Hides Shorebird from the status bar in this app.',
            icon: 'eye-off',
            payload: _dismiss,
          ),
      ],
      placeholder: 'Shorebird',
      position: clickPosition,
    );

    switch (picked?.payload) {
      case _explain:
        await explain();
      case _docs:
        await _window.openUrl(docsUrl);
      case _dismiss:
        if (project != null) {
          await _controller.store.setFlag(project.root, flagDismissed);
          await _controller.updateStatus();
        }
      case final String command:
        await _context.commands.executeCommand(
          command,
          clickArgs,
        );
    }
  }

  static const _explain = '\u0000explain';
  static const _docs = '\u0000docs';
  static const _dismiss = '\u0000dismiss';

  /// The few ideas a newcomer needs, in one message.
  Future<void> explain() => _controller.notices.ask(
        [
          'A release is a build of your app made with Shorebird. You ship it '
              'to the stores like any build.',
          'A patch updates the Dart code of a release, without a store '
              "review. It can't change native code or plugins' native code: "
              'those need a new release.',
          'On Android and iOS a patch ships changed assets too, when the '
              'release was made with Flutter $assetsFlutterVersion or later. '
              'A new font still needs a new release.',
          'The app downloads a patch in the background when it starts, and '
              'runs it from the next start: keep the app open until the '
              'download ends, then close it fully and open it again. Debug '
              'builds, the iOS Simulator and builds not made by Shorebird '
              'never get patches.',
          'Patches go to a track. Publish to staging, try it with Preview, '
              'then promote it to stable for everyone.',
          'The status bar says whether your code can ship as a patch: '
              'Patchable, or Needs release.',
          "Open Shorebird's docs?",
        ].join('\n\n'),
        () async {
          await _window.openUrl(docsUrl);
        },
      );

  /// Runs the official installer in a terminal, then watches for Shorebird
  /// to appear.
  Future<void> install() async {
    if (await _controller.cli.locate() case final path?) {
      await _say('Shorebird is already installed at $path.');
      return;
    }

    final confirmed = await _window.showConfirmDialog(
      'Install Shorebird with its official installer?\n\n'
      'It runs in a terminal, puts Shorebird in ~/.shorebird and adds it to '
      'your PATH. It needs git and about 3 GB, and takes a few minutes the '
      'first time.',
      title: pluginName,
    );
    if (!confirmed) {
      return;
    }

    final terminal = await _window.createTerminal(name: 'Install Shorebird');
    _watchInstall(terminal);
    await terminal.sendText(switch (io.Platform.isWindows) {
      true => installCommandWindows,
      false => installCommandUnix,
    });
    await terminal.show();
  }

  /// Follows the installer's output: it ends with "Shorebird has been
  /// installed!", or an "Error:" line.
  void _watchInstall(LumideTerminal terminal) {
    _installWatch?.dispose();
    var tail = '';
    var done = false;
    _installWatch = terminal.onData((data) {
      if (done) {
        return;
      }
      tail = stripAnsi('$tail$data');
      if (tail.length > 4096) {
        tail = tail.substring(tail.length - 4096);
      }

      if (tail.contains('Shorebird has been installed')) {
        done = true;
        unawaited(_installed());
        return;
      }
      final error = RegExp(r'Error: ([^\n]+)').firstMatch(tail);
      if (error != null) {
        done = true;
        unawaited(
          _say(
            "Shorebird couldn't install: ${error.group(1)?.trim()} "
            'The terminal has the details.',
            type: MessageType.error,
          ).catchError((_) {}),
        );
      }
    });
  }

  Future<void> _installed() async {
    _installWatch?.dispose();
    _installWatch = null;
    try {
      await _controller.cli.locate();
      await _controller.updateStatus();
      await _say(
          'Shorebird is installed. Next, sign in: Shorebird: Get Started.');
    } catch (_) {}
  }

  /// `shorebird upgrade` in a terminal, where its progress shows.
  Future<void> update() async {
    final executable = await _controller.cli.locate();
    if (executable == null) {
      await _say('Shorebird is not installed yet. Run Shorebird: Install.');
      return;
    }
    if (_controller.runner.isRunning) {
      await _say(
        'Wait for the Shorebird command that runs to end, then update.',
        type: MessageType.warning,
      );
      return;
    }

    final terminal = await _window.createTerminal(name: 'Update Shorebird');
    _controller.updates.updatingSince = DateTime.now();
    _watchUpdate(terminal);
    await terminal.sendText(
      TerminalRunner.commandLine(
        executable: executable,
        arguments: ['upgrade'],
        workingDirectory: io.Directory.systemTemp.path,
        windows: io.Platform.isWindows,
      ),
    );
    await terminal.show();
  }

  /// Follows `shorebird upgrade`: it ends with "Updated successfully.",
  /// "already at the latest version", or a line ending in "failed: …".
  void _watchUpdate(LumideTerminal terminal) {
    _updateWatch?.dispose();
    var tail = '';
    _updateWatch = terminal.onData((data) {
      tail = stripAnsi('$tail$data');
      if (tail.length > 4096) {
        tail = tail.substring(tail.length - 4096);
      }

      final updated = tail.contains('Updated successfully') ||
          tail.contains('already at the latest version');
      final failure = RegExp(r'(?:Updating|Checking for updates|Fetching '
              r'current version) failed: ([^\n]+)')
          .firstMatch(tail);
      if (!updated && failure == null) {
        return;
      }

      _updateWatch?.dispose();
      _updateWatch = null;
      _controller.updates.updatingSince = null;
      if (failure != null) {
        unawaited(
          _say(
            "Shorebird couldn't update: ${failure.group(1)?.trim()}",
            type: MessageType.error,
          ).catchError((_) {}),
        );
        return;
      }
      unawaited(_updated().catchError((_) {}));
    });
  }

  Future<void> _updated() async {
    await _controller.shorebirdUpdated();
    await _say('Shorebird is up to date.');
  }

  /// `shorebird login`: Shorebird opens the browser; when it can't, its
  /// device code shows in Lumide's sign-in dialog.
  Future<void> logIn() async {
    if (!await _controller.ensureReady(needsAccount: false)) {
      return;
    }
    if (ShorebirdAccount.read() case final account?) {
      await _say('Already signed in as ${account.label}.');
      return;
    }

    final folder = _controller.active?.root ?? io.Directory.systemTemp.path;
    var shownCode = false;
    final result = await _controller.runner.run(
      ShorebirdProject(folder),
      title: 'Shorebird: Sign in in your browser',
      arguments: ['login'],
      build: false,
      onOutput: (text) {
        if (shownCode) {
          return;
        }
        final match = RegExp(
          r'visit:\s+(\S+)\s+and enter this code:\s+(\S+)',
        ).firstMatch(text);
        if (match == null) {
          return;
        }
        shownCode = true;
        unawaited(
          _window.showDeviceAuthDialog(
            userCode: match.group(2) ?? '',
            verificationUri: match.group(1) ?? '',
          ),
        );
      },
    );
    await _controller.refreshAccount();

    switch (result) {
      case ShorebirdSuccess():
        await _say(
          'Signed in to Shorebird as ${_controller.account?.label ?? 'you'}.',
        );
      case ShorebirdFailure(code: 'cancelled'):
        break;
      case final ShorebirdFailure failure
          when failure.message.contains('could not find a Shorebird account'):
        final create = await _window.showConfirmDialog(
          'There is no Shorebird account for this sign-in yet. Create one in '
          'the Shorebird console, then sign in again.\n\nOpen the console?',
          title: pluginName,
        );
        if (create) {
          await _window.openUrl(consoleUrl);
        }
      case final ShorebirdFailure failure:
        await _say(
          "Couldn't sign in. ${failure.fullMessage}",
          type: MessageType.error,
        );
    }
  }

  /// `shorebird init` without its prompts: asks for the app's name and
  /// organization here, then says what changed and offers the next step.
  Future<void> init() async {
    final project = await _controller.pickProject(initialized: false);
    if (project == null || !await _controller.ensureReady()) {
      return;
    }

    final name = await _window.showInputBox(
      prompt: 'Name of the app on Shorebird',
      value: project.name,
      title: pluginName,
    );
    if (name == null || name.trim().isEmpty) {
      return;
    }

    final orgId = await pickOrganization(project.root, project.name);
    if (orgId == noOrganization) {
      return;
    }

    final result = await _controller.runner.run(
      project,
      title: 'Shorebird: Adding Shorebird to ${project.name}',
      arguments: [
        'init',
        '--display-name',
        name.trim(),
        if (orgId != null) ...['--org-id', orgId],
      ],
      build: false,
    );
    if (result case final ShorebirdFailure failure) {
      await _say(
        "Couldn't add Shorebird. ${failure.fullMessage}",
        type: MessageType.error,
      );
      return;
    }

    await _controller.discover();
    if (_controller.projects[project.root] case final added?) {
      _controller.active = added;
      await _controller.refresh(added);
    }
    final release = await _window.showConfirmDialog(
      'Shorebird is set up in ${project.name}.\n\n'
      'It created the app on Shorebird and wrote its ID to shorebird.yaml. '
      'Commit that file: every build reads it. It also listed shorebird.yaml '
      "in pubspec.yaml's assets, and let Android apps reach the internet to "
      'download patches.\n\n'
      'Next, make your first release. Release now?',
      title: pluginName,
    );
    if (release) {
      await _context.commands.executeCommand(cmdRelease, clickArgs);
    }
  }

  /// What [pickOrganization] answers when there is none to pick.
  static const noOrganization = '\u0000none';

  /// The organization to create app [name] in: null when there's only
  /// one, so Shorebird picks it; [noOrganization] when the user cancels or
  /// can't create apps anywhere.
  Future<String?> pickOrganization(String folder, String name) async {
    final listed = await _controller.cli.run(
      ['orgs', 'list'],
      workingDirectory: folder,
    );
    final organizations = switch (listed) {
      ShorebirdSuccess(data: {'organizations': final List list}) => [
          for (final org in list)
            if (org
                case {
                  'id': final Object id,
                  'name': final String name,
                  'role': 'owner' || 'admin' || 'appManager',
                })
              (id: '$id', name: name),
        ],
      _ => null,
    };
    if (organizations == null || organizations.length == 1) {
      return null;
    }
    if (organizations.isEmpty) {
      await _say(
        "Your account can't create apps in any organization. Ask an admin "
        'of your organization to make you an app manager.',
        type: MessageType.warning,
      );
      return noOrganization;
    }

    final picked = await _window.showQuickPick(
      [
        for (final org in organizations)
          QuickPickItem(label: org.name, icon: 'users', payload: org.id),
      ],
      placeholder: 'Organization for $name',
      position: clickPosition,
    );
    return switch (picked?.payload) {
      final String id => id,
      _ => noOrganization,
    };
  }

  /// Adds `shorebird_code_push`, for apps that check for patches
  /// themselves, such as to offer a restart once one is downloaded.
  Future<void> addUpdater() async {
    final project = await _controller.pickProject();
    if (project == null) {
      return;
    }

    final added = await _window.withProgress(
      title: 'Shorebird: Adding shorebird_code_push',
      task: (_) => _context.sdks.run(
        LumideSdkResolveRequest(
          kind: LumideSdkKind.flutter,
          workspacePath: project.workspaceFolder ?? project.root,
        ),
        ['pub', 'add', 'shorebird_code_push'],
        workingDirectory: project.root,
      ),
    );
    if (added.exitCode != 0) {
      await _say(
        "Couldn't add shorebird_code_push: ${added.stderr.trim()}",
        type: MessageType.error,
      );
      return;
    }

    await _say(
      'Added shorebird_code_push. Type shorebirdUpdate in Dart for a snippet.',
    );
  }

  /// Whether [project] has a release, from what is known now: a release
  /// to compare with, or releases loaded earlier. Loads them in the
  /// background for next time, so the checklist opens at once.
  Future<bool> _hasReleases(ShorebirdProject project) async {
    final flavor = _controller.flavorOf(project);
    final appId = project.yaml.appIdFor(flavor);
    if (appId != null &&
        _controller.store.active(project.root, appId) != null) {
      return true;
    }
    if (_controller.releases.cached(project, flavor: flavor) case final list?) {
      return list.isNotEmpty;
    }
    unawaited(
      _controller.releases
          .list(project, flavor: flavor)
          .then((_) {}, onError: (_) {}),
    );
    return false;
  }

  Future<void> _say(String message, {MessageType type = MessageType.info}) =>
      _controller.notices.say(message, type: type);

  void dispose() {
    _installWatch?.dispose();
    _updateWatch?.dispose();
  }
}
