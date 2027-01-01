import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline_store.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/doctor/doctor_report.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint_reader.dart';
import 'package:lumide_shorebird/src/flows/click.dart';
import 'package:lumide_shorebird/src/flows/notices.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/flutter_version.dart';
import 'package:lumide_shorebird/src/services/patchability_service.dart';
import 'package:lumide_shorebird/src/services/patches_service.dart';
import 'package:lumide_shorebird/src/services/releases_service.dart';
import 'package:lumide_shorebird/src/services/shorebird_runner.dart';
import 'package:lumide_shorebird/src/services/status_bar_service.dart';
import 'package:lumide_shorebird/src/services/terminal_runner.dart';
import 'package:lumide_shorebird/src/services/updates_service.dart';
import 'package:path/path.dart' as p;

/// The plugin's state: the workspace's Shorebird projects, the active one,
/// the account, and everything that reacts to their files.
class ShorebirdController {
  ShorebirdController(
    this.context, {
    required this.store,
    required this.log,
    String? iconPath,
  })  : cli = ShorebirdCli(context.shell),
        statusBar = StatusBarService(context, iconPath: iconPath),
        updates = UpdatesService(context.shell) {
    releases = ReleasesService(cli, onListed: keepReleases);
    patches = PatchesService(cli);
    runner = ShorebirdRunner(context, cli);
    terminal = TerminalRunner(context);
    flutterVersions = FlutterVersionResolver(context, cli);
    patchability = PatchabilityService(
      context,
      store,
      log: log,
      onChanged: (project) {
        if (project.root == active?.root) {
          unawaited(_guard('the status bar', updateStatus));
        }
      },
    );
  }

  final LumideContext context;

  /// Toasts for a line, dialogs for more.
  late final notices = Notices(context.window);
  final BaselineStore store;
  final void Function(String message) log;
  final ShorebirdCli cli;
  final StatusBarService statusBar;
  final UpdatesService updates;
  late final ReleasesService releases;
  late final PatchesService patches;
  late final ShorebirdRunner runner;
  late final TerminalRunner terminal;
  late final FlutterVersionResolver flutterVersions;
  late final PatchabilityService patchability;

  /// Projects with a `shorebird.yaml`, by root.
  final projects = <String, ShorebirdProject>{};

  /// The project of the active editor, else the first.
  ShorebirdProject? active;
  ShorebirdAccount? account;
  var doctorOnSave = true;
  var checkForUpdates = true;

  final _subscriptions = <LumideDisposable>[];
  final _doctorTimers = <String, Timer>{};
  Timer? _updateTimer;
  final _doctorPaths = <String, Set<String>>{};
  final _releaseTried = <String, DateTime>{};
  final _doctorsRunning = <String, Future<ShorebirdResult>>{};
  final _configPublished = <String, String>{};
  Future<void>? _discovering;
  var _discoverAgain = false;
  var _disposed = false;

  /// Starts watching the workspace. The first scan runs after activation,
  /// so a large workspace doesn't hold Lumide up.
  Future<void> start() async {
    await loadSettings();
    account = ShorebirdAccount.read();
    await cli.locate();

    _subscriptions.addAll([
      context.workspace.onDidChangeFiles(_onFilesChanged),
      context.workspace.onDidSaveTextDocument(_onSaved),
      context.editor.onDidChangeActiveDocument(_onActiveDocument),
      context.workspace.onDidChangeWorkspaceFolders(
        (_) => unawaited(
          _guard('finding apps', () async {
            await discover();
            await refreshAll();
          }),
        ),
      ),
      context.workspace.onDidChangeConfiguration(
        (_) => unawaited(_guard('reading settings', loadSettings)),
      ),
      context.launch.onDidStart(_onLaunchStarted),
      context.window.onDidChangeFocus((focused) {
        if (focused) {
          unawaited(_guard('reading the account', refreshAccount));
        }
      }),
    ]);

    unawaited(_guard('the first scan', () async {
      await discover();
      await refreshAll();
      if (active case final project? when project.isInitialized) {
        await runDoctor(project, quiet: true);
      }
    }));
    _scheduleUpdateChecks();
  }

  /// How often [lookForUpdate] runs while Lumide stays open.
  static const updateCheckInterval = Duration(days: 1);

  /// Store flags are per project; a Shorebird update concerns them all.
  static const _everyProject = '';

  void _scheduleUpdateChecks() {
    _updateTimer?.cancel();
    _updateTimer = null;
    if (!checkForUpdates) {
      updates.available = null;
      return;
    }
    unawaited(_guard('checking for a Shorebird update', lookForUpdate));
    _updateTimer = Timer.periodic(
      updateCheckInterval,
      (_) =>
          unawaited(_guard('checking for a Shorebird update', lookForUpdate)),
    );
  }

  /// Checks for a newer Shorebird, and says so once for each version.
  Future<void> lookForUpdate() async {
    final executable = cli.executable;
    if (!checkForUpdates || executable == null) {
      return;
    }

    final update = await updates.check(executable);
    if (update == null || _disposed) {
      return;
    }
    final flag = 'updateNotified:${update.latest}';
    if (store.flag(_everyProject, flag)) {
      return;
    }

    await store.setFlag(_everyProject, flag);
    await notices.say(
      'Shorebird ${update.latest} is out. Update it from the Shorebird menu.',
    );
  }

  /// Refreshes every project, the active one first.
  Future<void> refreshAll() async {
    final ordered = [
      if (active case final project?) project,
      ...projects.values.where((project) => project.root != active?.root),
    ];
    for (final project in ordered) {
      if (_disposed) {
        return;
      }
      await refresh(project);
    }
  }

  /// Runs [work] without letting its failure escape into the plugin.
  Future<void> _guard(String what, Future<void> Function() work) async {
    try {
      await work();
    } catch (error, stackTrace) {
      log('Shorebird: $what failed: $error\n$stackTrace');
    }
  }

  Future<void> loadSettings() async {
    final path = await context.workspace.getConfiguration(settingPath);
    final configured = switch (path) {
      final String path when path.trim().isNotEmpty => path.trim(),
      _ => null,
    };
    if (configured != cli.configuredPath) {
      cli.configuredPath = configured;
      await cli.locate();
      await updateStatus();
    }
    doctorOnSave =
        await context.workspace.getConfiguration(settingDoctorOnSave) != false;

    final checks =
        await context.workspace.getConfiguration(settingCheckForUpdates) !=
            false;
    if (checks != checkForUpdates) {
      checkForUpdates = checks;
      if (_subscriptions.isNotEmpty) {
        _scheduleUpdateChecks();
      }
    }
  }

  /// Finds the workspace's Shorebird projects, and its Flutter apps without
  /// Shorebird yet, to set it up in. Calls while one runs are folded into
  /// one more run after it.
  Future<void> discover() async {
    if (_discovering case final running?) {
      _discoverAgain = true;
      return running;
    }
    final run = _discover();
    _discovering = run;
    try {
      await run;
    } finally {
      _discovering = null;
    }
    if (_discoverAgain && !_disposed) {
      _discoverAgain = false;
      await discover();
    }
  }

  Future<void> _discover() async {
    final folders = [
      for (final folder in await context.workspace.getWorkspaceFolders())
        if (folder.uri.startsWith('file:')) Uri.parse(folder.uri).toFilePath(),
    ];
    final found = <String, ShorebirdProject>{};
    void add(String uri) {
      if (!uri.startsWith('file:')) {
        return;
      }
      final path = Uri.parse(uri).toFilePath();
      if (p.split(path).any(_generatedFolders.contains)) {
        return;
      }
      final root = p.dirname(path);
      if (found.containsKey(root)) {
        return;
      }
      final hasShorebird = io.File(p.join(root, 'shorebird.yaml')).existsSync();
      if (!hasShorebird && !ShorebirdProject.isFlutterApp(root)) {
        return;
      }
      if (hasShorebird && !io.File(p.join(root, 'pubspec.yaml')).existsSync()) {
        return;
      }
      found[root] = projects[root] ??
          ShorebirdProject(
            root,
            workspaceFolder: folders
                .where((folder) => folder == root || p.isWithin(folder, root))
                .fold<String?>(
                  null,
                  (deepest, folder) => switch (deepest) {
                    final deepest? when deepest.length >= folder.length =>
                      deepest,
                    _ => folder,
                  },
                ),
          );
    }

    final yamls = await context.workspace.findFiles(
      '**/shorebird.yaml',
      maxResults: 200,
    );
    for (final uri in yamls) {
      add(uri);
    }
    final pubspecs = await context.workspace.findFiles(
      '**/pubspec.yaml',
      maxResults: 200,
    );
    for (final uri in pubspecs) {
      add(uri);
    }

    if (_disposed) {
      return;
    }
    for (final gone in projects.keys.toSet().difference(found.keys.toSet())) {
      await _clearProject(gone);
    }
    projects
      ..clear()
      ..addAll(found);

    if (active == null || !projects.containsKey(active?.root)) {
      active = projects.values
              .where((project) => project.isInitialized)
              .firstOrNull ??
          projects.values.firstOrNull;
    }
    await updateStatus();
  }

  static const _generatedFolders = {
    'build',
    '.dart_tool',
    'ephemeral',
    'Pods',
    '.symlinks',
    'flutter_assets',
    'node_modules',
    '.git',
    '.fvm',
    '.pub-cache',
    '.pub',
  };

  /// The flavor picked for [project], if it still has it.
  String? flavorOf(ShorebirdProject project) {
    final flavor = store.flavor(project.root);
    if (flavor == null || !project.yaml.flavors.containsKey(flavor)) {
      return null;
    }
    return flavor;
  }

  String? appIdOf(ShorebirdProject project) =>
      project.yaml.appIdFor(flavorOf(project));

  /// Reads [project]'s files again: diagnostics, patchability, status.
  Future<void> refresh(ShorebirdProject project) async {
    if (_disposed) {
      return;
    }
    project.reload();
    await _publishConfigProblems(project);
    await patchability.refresh(project, appId: appIdOf(project));
    unawaited(_guard('finding the release', () => _followRelease(project)));
  }

  Future<void> refreshAccount() async {
    final previous = account?.label;
    account = ShorebirdAccount.read();
    if (account?.label == previous) {
      return;
    }
    await updateStatus();
    if (active case final project?) {
      unawaited(_guard('finding the release', () => _followRelease(project)));
    }
  }

  /// Keeps what Shorebird said about [project]'s [releases], and compares
  /// the code again when that changed: a release decides whether its patches
  /// carry assets.
  Future<void> keepReleases(
    ShorebirdProject project,
    List<ShorebirdRelease> releases,
  ) async {
    if (await store.keepReleases(project.root, releases)) {
      await patchability.refresh(project, appId: appIdOf(project));
    }
  }

  /// Asks again what the Shorebird before an update answered.
  Future<void> shorebirdUpdated() async {
    updates.available = null;
    releases.reset();
    _releaseTried.clear();
    await cli.locate();
    await refreshAll();
    await updateStatus();
  }

  Future<void> updateStatus() async {
    if (_disposed) {
      return;
    }
    final project = active;
    if (project == null) {
      await statusBar.hide();
      return;
    }
    if (!project.isInitialized && store.flag(project.root, flagDismissed)) {
      await statusBar.hide();
      return;
    }
    await statusBar.show(
      StatusSnapshot(
        project: project,
        installed: cli.executable != null,
        account: account,
        flavor: flavorOf(project),
        patchability: patchability.of(project),
      ),
    );
  }

  /// The active project, or the one the user picks when there are several:
  /// apps with Shorebird set up, or when [initialized] is false, apps
  /// without it. Offers Get Started when there is none.
  Future<ShorebirdProject?> pickProject({bool initialized = true}) async {
    final candidates = projects.values
        .where((project) => project.isInitialized == initialized)
        .toList();
    if (candidates.isEmpty) {
      if (!initialized) {
        await notices.say(
          switch (projects.isEmpty) {
            true => 'Open a Flutter app to set up Shorebird.',
            false => 'Shorebird is already set up in this workspace.',
          },
        );
        return null;
      }
      final start = await context.window.showConfirmDialog(
        switch (projects.isEmpty) {
          true => 'No Flutter app with Shorebird in this workspace. Open a '
              'Flutter app, then set it up with Shorebird: Get Started.',
          false => "Shorebird isn't set up in this app yet. Set it up now?",
        },
        title: pluginName,
      );
      if (start && projects.isNotEmpty) {
        await context.commands.executeCommand(cmdGetStarted, clickArgs);
      }
      return null;
    }
    if (candidates.length == 1) {
      return candidates.single;
    }
    if (candidates.any((project) => project.root == active?.root)) {
      return active;
    }

    final picked = await context.window.showQuickPick(
      [
        for (final project in candidates)
          QuickPickItem(
            label: project.name,
            tooltip: project.root,
            payload: project.root,
          ),
      ],
      placeholder: 'Flutter app',
      position: clickPosition,
    );
    return projects[picked?.payload];
  }

  /// Checks Shorebird is installed and signed in, and offers to fix either.
  Future<bool> ensureReady({bool needsAccount = true}) async {
    if (cli.executable == null && await cli.locate() == null) {
      final install = await context.window.showConfirmDialog(
        "Shorebird isn't installed yet. Install it now?",
        title: pluginName,
      );
      if (install) {
        await context.commands.executeCommand(cmdInstall, clickArgs);
      }
      return false;
    }
    if (!needsAccount) {
      return true;
    }

    account = ShorebirdAccount.read();
    if (account != null) {
      return true;
    }
    final login = await context.window.showConfirmDialog(
      'Sign in to Shorebird first. New to Shorebird? You can create a free '
      'account as you sign in.\n\nSign in now?',
      title: pluginName,
    );
    if (login) {
      await context.commands.executeCommand(cmdLogin, clickArgs);
    }
    return false;
  }

  /// Runs `shorebird doctor` for [project] and puts its issues on the
  /// files they are about. [quiet] skips the message when all is well.
  Future<void> runDoctor(ShorebirdProject project, {bool quiet = false}) async {
    if (cli.executable == null) {
      if (!quiet) {
        await ensureReady(needsAccount: false);
      }
      return;
    }
    // A run already going, such as the one at start-up, answers this one.
    final running = _doctorsRunning[project.root];
    final run = running ?? cli.run(['doctor'], workingDirectory: project.root);
    _doctorsRunning[project.root] = run;

    final ShorebirdResult result;
    try {
      result = await run;
    } finally {
      if (running == null) {
        _doctorsRunning.remove(project.root)?.ignore();
      }
    }
    if (_disposed) {
      return;
    }
    switch (result) {
      case ShorebirdSuccess(:final data):
        final report = DoctorReport.from(data, project.root);
        await _publishDoctor(project, report);
        if (!quiet) {
          await notices.say(
            switch (report.count) {
              0 => 'Shorebird found no issues.',
              1 => 'Shorebird found 1 issue. It is in Problems.',
              final count => 'Shorebird found $count issues. They are in '
                  'Problems.',
            },
          );
        }
      case final ShorebirdFailure failure:
        log('shorebird doctor failed: ${failure.fullMessage}');
        if (!quiet) {
          await notices.say(failure.fullMessage, type: MessageType.error);
        }
    }
  }

  Future<void> _publishDoctor(
    ShorebirdProject project,
    DoctorReport report,
  ) async {
    final diagnostics = {
      for (final MapEntry(key: path, value: list) in report.diagnostics.entries)
        Uri.file(path).toString(): list,
    };
    if (report.unplaced.isNotEmpty) {
      final uri = Uri.file(project.yamlPath).toString();
      diagnostics[uri] = [
        ...?diagnostics[uri],
        for (final message in report.unplaced)
          LumideDiagnostic(
            message: message,
            startLine: 0,
            severity: LumideDiagnosticSeverity.information,
            source: 'shorebird doctor',
          ),
      ];
    }

    final previous = _doctorPaths[project.root] ?? const {};
    for (final uri in previous.difference(diagnostics.keys.toSet())) {
      await context.languages.clearDiagnostics(collectionDoctor, uri: uri);
    }
    for (final MapEntry(key: uri, value: list) in diagnostics.entries) {
      await context.languages.setDiagnostics(collectionDoctor, uri, list);
    }
    _doctorPaths[project.root] = diagnostics.keys.toSet();
  }

  /// Puts [project]'s `shorebird.yaml` and `pubspec.yaml` problems in
  /// Problems, when they changed.
  Future<void> _publishConfigProblems(ShorebirdProject project) async {
    if (_disposed) {
      return;
    }
    for (final (path, problems) in [
      (project.yamlPath, project.yaml.problems),
      (project.pubspecPath, project.pubspec.problems),
    ]) {
      final uri = Uri.file(path).toString();
      final text = problems
          .map((problem) => '${problem.startLine}:${problem.startColumn}:'
              '${problem.message}')
          .join('\n');
      if (_configPublished[uri] == text) {
        continue;
      }
      _configPublished[uri] = text;
      if (problems.isEmpty) {
        await context.languages.clearDiagnostics(collectionConfig, uri: uri);
        continue;
      }
      await context.languages.setDiagnostics(collectionConfig, uri, problems);
    }
  }

  /// Finds the release to compare [project] with when it has none yet, and
  /// asks Shorebird whether the one it has takes assets in patches, until it
  /// says so.
  Future<void> _followRelease(ShorebirdProject project) async {
    final appId = appIdOf(project);
    final key = '${project.root}|$appId';
    final tried = _releaseTried[key];
    if (appId == null ||
        account == null ||
        cli.executable == null ||
        (tried != null &&
            DateTime.now().difference(tried) < const Duration(minutes: 10))) {
      return;
    }

    final baseline = store.active(project.root, appId);
    if (baseline == null) {
      _releaseTried[key] = DateTime.now();
      await _autoBaseline(project, appId);
      return;
    }
    final flavor = flavorOf(project);
    final release = store.release(project.root, appId, baseline.version);
    if (release?.supportsAssets == null &&
        releases.cached(project, flavor: flavor) == null) {
      _releaseTried[key] = DateTime.now();
      await releases.list(project, flavor: flavor);
    }
  }

  /// Compares [project] with its newest release when the repository tags
  /// that release.
  Future<void> _autoBaseline(ShorebirdProject project, String appId) async {
    final git = await patchability.gitFor(project);
    if (git == null) {
      return;
    }
    final flavor = flavorOf(project);
    final (list, failure) = await releases.list(project, flavor: flavor);
    if (failure != null) {
      // Offline, say: try again after the wait above, not never.
      return;
    }
    final newest = list?.firstOrNull;
    if (newest == null) {
      return;
    }

    final tag = await ReleasesService.findTag(
      git,
      newest.version,
      flavor: flavor,
    );
    if (tag == null) {
      log('No tag for release ${newest.version}; pick its commit with '
          'Compare with Release.');
      return;
    }
    if (_disposed || store.active(project.root, appId) != null) {
      // The user picked a release meanwhile.
      return;
    }
    await patchability.baselineFromRef(
      project,
      appId: appId,
      version: newest.version,
      ref: tag,
    );
    log('Comparing ${project.name} with release ${newest.version} ($tag).');
  }

  void _onFilesChanged(LumideFileChangeEvent event) {
    final touched = <ShorebirdProject>{};
    var rescan = false;
    final current = [...projects.values];
    for (final change in event.changes) {
      if (!change.uri.startsWith('file:')) {
        continue;
      }
      final path = Uri.parse(change.uri).toFilePath();
      if (p.split(path).any(_generatedFolders.contains)) {
        continue;
      }
      final name = p.basename(path);
      if (name == 'shorebird.yaml' ||
          (name == 'pubspec.yaml' &&
              change.type != LumideFileChangeType.changed)) {
        rescan = true;
      }
      for (final project in current) {
        if (p.isWithin(project.root, path) && _matters(project, path)) {
          touched.add(project);
        }
      }
    }

    if (rescan) {
      unawaited(
        _guard('finding apps', () async {
          await discover();
          await refreshAll();
        }),
      );
      return;
    }
    for (final project in touched) {
      project.reload();
      unawaited(
        _guard('checking the config', () => _publishConfigProblems(project)),
      );
      patchability.schedule(project, appId: appIdOf(project));
    }
  }

  /// Whether a change to [path] can change [project]'s fingerprint.
  bool _matters(ShorebirdProject project, String path) {
    final relative =
        p.posix.joinAll(p.split(p.relative(path, from: project.root)));
    return FingerprintReader.isNativePath(relative) ||
        _isConfig(project, path) ||
        FingerprintReader.isAssetPath(
          relative,
          project.pubspec.assets,
          project.pubspec.fonts,
        );
  }

  bool _isConfig(ShorebirdProject project, String path) => {
        project.yamlPath,
        project.pubspecPath,
        project.lockPath,
        p.join(project.root, '.flutter-plugins-dependencies'),
      }.contains(path);

  void _onSaved(String uri) {
    if (!doctorOnSave) {
      return;
    }
    final path = Uri.parse(uri).toFilePath();
    final name = p.basename(path);
    final watched = name == 'AndroidManifest.xml' ||
        name == 'project.pbxproj' ||
        name.endsWith('.entitlements') ||
        name.startsWith('build.gradle') ||
        name == 'shorebird.yaml';
    if (!watched) {
      return;
    }
    for (final project in [...projects.values]) {
      if (!project.isInitialized || !p.isWithin(project.root, path)) {
        continue;
      }
      _doctorTimers[project.root]?.cancel();
      _doctorTimers[project.root] = Timer(
        const Duration(seconds: 2),
        () => unawaited(
          _guard('shorebird doctor', () => runDoctor(project, quiet: true)),
        ),
      );
    }
  }

  /// The first time a Flutter app with Shorebird runs from Lumide, says
  /// that such runs never get patches, and how to try one.
  void _onLaunchStarted(LumideLaunchEvent event) {
    if (!event.providerId.contains('flutter') ||
        event.kind == LumideLaunchKind.test) {
      return;
    }
    final folder = event.workspaceFolder;
    final project = projects.values
        .where(
          (project) =>
              project.isInitialized &&
              (folder == null ||
                  p.equals(project.root, folder) ||
                  p.isWithin(folder, project.root) ||
                  p.isWithin(project.root, folder)),
        )
        .firstOrNull;
    if (project == null || store.flag(project.root, flagDebugTip)) {
      return;
    }

    unawaited(
      _guard('the debug tip', () async {
        await store.setFlag(project.root, flagDebugTip);
        await notices.say(
          "Runs from Lumide don't get patches. To try one: Shorebird: "
          'Preview Release.',
        );
      }),
    );
  }

  void _onActiveDocument(String? uri) {
    if (uri == null || !uri.startsWith('file:')) {
      return;
    }
    final path = Uri.parse(uri).toFilePath();
    // The innermost app, for an example app inside a plugin.
    final project = projects.values
        .where((project) => p.isWithin(project.root, path))
        .fold<ShorebirdProject?>(
          null,
          (deepest, project) => switch (deepest) {
            final deepest? when deepest.root.length >= project.root.length =>
              deepest,
            _ => project,
          },
        );
    if (project == null || project.root == active?.root) {
      return;
    }
    active = project;
    unawaited(_guard('the status bar', updateStatus));
  }

  Future<void> _clearProject(String root) async {
    _doctorTimers.remove(root)?.cancel();
    await patchability.forget(root);
    for (final path in ['shorebird.yaml', 'pubspec.yaml']) {
      _configPublished.remove(Uri.file(p.join(root, path)).toString());
    }
    for (final path in ['shorebird.yaml', 'pubspec.yaml']) {
      await context.languages.clearDiagnostics(
        collectionConfig,
        uri: Uri.file(p.join(root, path)).toString(),
      );
    }
    for (final uri in _doctorPaths.remove(root) ?? const <String>{}) {
      await context.languages.clearDiagnostics(collectionDoctor, uri: uri);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final subscription in _subscriptions) {
      subscription.dispose();
    }
    for (final timer in _doctorTimers.values) {
      timer.cancel();
    }
    _updateTimer?.cancel();
    await cli.dispose();
    await _guard('closing', () async {
      await patchability.dispose();
      await runner.dispose();
      await statusBar.dispose();
      await context.languages.clearDiagnostics(collectionConfig);
      await context.languages.clearDiagnostics(collectionDoctor);
    });
  }
}
