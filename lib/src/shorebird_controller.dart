import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline_store.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/doctor/doctor_report.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint_reader.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:lumide_shorebird/src/services/flutter_version.dart';
import 'package:lumide_shorebird/src/services/patchability_service.dart';
import 'package:lumide_shorebird/src/services/releases_service.dart';
import 'package:lumide_shorebird/src/services/shorebird_runner.dart';
import 'package:lumide_shorebird/src/services/status_bar_service.dart';
import 'package:lumide_shorebird/src/services/terminal_runner.dart';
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
        statusBar = StatusBarService(context, iconPath: iconPath) {
    releases = ReleasesService(cli);
    runner = ShorebirdRunner(context, cli);
    terminal = TerminalRunner(context);
    flutterVersions = FlutterVersionResolver(context, cli);
    patchability = PatchabilityService(
      context,
      store,
      onChanged: (project) {
        if (project.root == active?.root) {
          unawaited(updateStatus());
        }
      },
    );
  }

  final LumideContext context;
  final BaselineStore store;
  final void Function(String message) log;
  final ShorebirdCli cli;
  final StatusBarService statusBar;
  late final ReleasesService releases;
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

  final _subscriptions = <LumideDisposable>[];
  final _doctorTimers = <String, Timer>{};
  final _doctorPaths = <String, Set<String>>{};
  final _autoBaselineTried = <String>{};

  Future<void> start() async {
    await loadSettings();
    account = ShorebirdAccount.read();
    await cli.locate();
    await discover();

    _subscriptions.addAll([
      context.workspace.onDidChangeFiles(_onFilesChanged),
      context.workspace.onDidSaveTextDocument(_onSaved),
      context.editor.onDidChangeActiveDocument(_onActiveDocument),
      context.workspace
          .onDidChangeWorkspaceFolders((_) => unawaited(discover())),
      context.workspace
          .onDidChangeConfiguration((_) => unawaited(loadSettings())),
      context.launch.onDidStart(_onLaunchStarted),
      context.window.onDidChangeFocus((focused) {
        if (focused) {
          unawaited(refreshAccount());
        }
      }),
    ]);

    for (final project in projects.values) {
      await refresh(project);
    }
    if (active case final project?) {
      unawaited(runDoctor(project, quiet: true));
    }
  }

  Future<void> loadSettings() async {
    final path = await context.workspace.getConfiguration(settingPath);
    cli.configuredPath = switch (path) {
      final String path when path.trim().isNotEmpty => path.trim(),
      _ => null,
    };
    doctorOnSave =
        await context.workspace.getConfiguration(settingDoctorOnSave) != false;
  }

  /// Finds the workspace's Shorebird projects, and its Flutter apps without
  /// Shorebird yet, to set it up in.
  Future<void> discover() async {
    final found = <String, ShorebirdProject>{};
    Future<void> add(String uri) async {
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
      final folder = await context.workspace.getWorkspaceFolder(uri);
      found[root] = projects[root] ??
          ShorebirdProject(
            root,
            workspaceFolder: switch (folder) {
              final folder? => Uri.parse(folder.uri).toFilePath(),
              null => null,
            },
          );
    }

    for (final uri in await context.workspace.findFiles('**/shorebird.yaml')) {
      await add(uri);
    }
    final pubspecs = await context.workspace.findFiles(
      '**/pubspec.yaml',
      maxResults: 200,
    );
    for (final uri in pubspecs) {
      await add(uri);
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
    'flutter_assets',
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
    project.reload();
    await _publishConfigProblems(project);
    await patchability.refresh(project, appId: appIdOf(project));
    unawaited(_autoBaseline(project));
  }

  Future<void> refreshAccount() async {
    final previous = account?.label;
    account = ShorebirdAccount.read();
    if (account?.label == previous) {
      return;
    }
    await updateStatus();
    if (active case final project?) {
      unawaited(_autoBaseline(project));
    }
  }

  Future<void> updateStatus() async {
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
        await context.window.showMessage(
          switch (projects.isEmpty) {
            true => 'Open a Flutter app to set up Shorebird.',
            false => 'Shorebird is already set up in this workspace.',
          },
          title: pluginName,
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
        await context.commands.executeCommand(cmdGetStarted);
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
            description: project.root,
            payload: project.root,
          ),
      ],
      placeholder: 'Flutter app',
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
        await context.commands.executeCommand(cmdInstall);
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
      await context.commands.executeCommand(cmdLogin);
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

    final result = await cli.run(['doctor'], workingDirectory: project.root);
    switch (result) {
      case ShorebirdSuccess(:final data):
        final report = DoctorReport.from(data, project.root);
        await _publishDoctor(project, report);
        if (!quiet) {
          await context.window.showMessage(
            switch (report.count) {
              0 => 'Shorebird found no issues.',
              1 => 'Shorebird found 1 issue. It is in Problems.',
              final count => 'Shorebird found $count issues. They are in '
                  'Problems.',
            },
            title: pluginName,
          );
        }
      case final ShorebirdFailure failure:
        log('shorebird doctor failed: ${failure.fullMessage}');
        if (!quiet) {
          await context.window.showMessage(
            failure.fullMessage,
            title: pluginName,
            type: MessageType.error,
          );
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

  Future<void> _publishConfigProblems(ShorebirdProject project) async {
    for (final (path, problems) in [
      (project.yamlPath, project.yaml.problems),
      (project.pubspecPath, project.pubspec.problems),
    ]) {
      final uri = Uri.file(path).toString();
      if (problems.isEmpty) {
        await context.languages.clearDiagnostics(collectionConfig, uri: uri);
        continue;
      }
      await context.languages.setDiagnostics(collectionConfig, uri, problems);
    }
  }

  /// Compares [project] with its newest release when it has no baseline
  /// yet and the repository tags that release.
  Future<void> _autoBaseline(ShorebirdProject project) async {
    final appId = appIdOf(project);
    if (appId == null ||
        account == null ||
        cli.executable == null ||
        store.active(project.root, appId) != null ||
        !_autoBaselineTried.add('${project.root}|$appId')) {
      return;
    }

    final git = await patchability.gitFor(project);
    if (git == null) {
      return;
    }
    final flavor = flavorOf(project);
    final (list, _) = await releases.list(project, flavor: flavor);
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
    for (final change in event.changes) {
      final path = Uri.parse(change.uri).toFilePath();
      if (p.basename(path) == 'shorebird.yaml') {
        rescan = true;
      }
      for (final project in projects.values) {
        if (p.isWithin(project.root, path) && _matters(project, path)) {
          touched.add(project);
        }
      }
    }

    if (rescan) {
      unawaited(discover().then((_) async {
        for (final project in projects.values) {
          await refresh(project);
        }
      }));
      return;
    }
    for (final project in touched) {
      project.reload();
      unawaited(_publishConfigProblems(project));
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
    for (final project in projects.values) {
      if (!p.isWithin(project.root, path)) {
        continue;
      }
      _doctorTimers[project.root]?.cancel();
      _doctorTimers[project.root] = Timer(
        const Duration(seconds: 2),
        () => unawaited(runDoctor(project, quiet: true)),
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

    unawaited(() async {
      await store.setFlag(project.root, flagDebugTip);
      await context.window.showMessage(
        'Runs from Lumide never get Shorebird patches: only builds made by '
        'Shorebird: Release do. To try a patch, publish it to staging, then '
        'use Shorebird: Preview Release and reopen the app twice.',
        title: pluginName,
      );
    }());
  }

  void _onActiveDocument(String? uri) {
    if (uri == null || !uri.startsWith('file:')) {
      return;
    }
    final path = Uri.parse(uri).toFilePath();
    for (final project in projects.values) {
      if (p.isWithin(project.root, path) && project.root != active?.root) {
        active = project;
        unawaited(updateStatus());
        return;
      }
    }
  }

  Future<void> _clearProject(String root) async {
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
    for (final subscription in _subscriptions) {
      subscription.dispose();
    }
    for (final timer in _doctorTimers.values) {
      timer.cancel();
    }
    await patchability.dispose();
    await runner.dispose();
    await statusBar.dispose();
    await context.languages.clearDiagnostics(collectionConfig);
    await context.languages.clearDiagnostics(collectionDoctor);
    cli.dispose();
  }
}
