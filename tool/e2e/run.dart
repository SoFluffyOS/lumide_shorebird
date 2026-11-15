// End-to-end run of the plugin against the real Shorebird CLI, on a copy of
// a Flutter app that `shorebird init` already set up.
//
//   dart run tool/e2e/run.dart <app> [--builds [--only <name>]] [--flutter <sdk>]
//
// The copy goes to a temporary folder, so the app itself is never changed.
// Without --builds, only what needs no build runs. With it, the copy is
// released for Android and patched to staging: that creates a release and
// patches on the app's Shorebird account.
import 'dart:async';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;

import 'fake_context.dart';

late FakeContext context;
late ShorebirdPlugin plugin;
late String app;
final failures = <String>[];

/// The version the build scenarios released.
var released = '1.0.0+1';
var checks = 0;

ShorebirdController get controller {
  final value = plugin.controller;
  if (value == null) {
    throw StateError('The plugin is not active.');
  }
  return value;
}

void check(bool ok, String what) {
  checks++;
  io.stdout.writeln('  ${switch (ok) {
    true => 'ok',
    false => 'FAILED',
  }}: $what');
  if (!ok) {
    failures.add(what);
  }
}

Future<void> waitFor(
  bool Function() condition,
  String what, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      check(false, 'timed out waiting for $what');
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Answers picks by the first item whose label contains [label].
QuickPickItem? Function(List<QuickPickItem>, String?) pick(
  Map<String, String> byPlaceholder,
) =>
    (items, placeholder) {
      for (final MapEntry(key: hint, value: label) in byPlaceholder.entries) {
        if (placeholder?.contains(hint) ?? false) {
          return items
                  .where((item) => !item.isSeparator && item.label == label)
                  .firstOrNull ??
              items
                  .where(
                      (item) => !item.isSeparator && item.label.contains(label))
                  .firstOrNull;
        }
      }
      throw StateError('No scripted answer for the pick "$placeholder"');
    };

bool shownContains(String text, {String? kind}) => context.window.shown.any(
      (shown) =>
          (kind == null || shown.kind.startsWith(kind)) &&
          shown.text.contains(text),
    );

void forget() => context.window.shown.clear();

String file(String path) => p.join(app, path);

Map<String, List<LumideDiagnostic>> diagnostics(String collection) =>
    context.languages.diagnostics[collection] ?? const {};

List<LumideDiagnostic> diagnosticsOn(String collection, String path) =>
    diagnostics(collection)[Uri.file(file(path)).toString()] ?? const [];

Future<void> scenario(String name, Future<void> Function() body) async {
  if (buildsRunning && !wanted(name)) {
    return;
  }
  io.stdout.writeln('\n== $name');
  forget();
  final watch = Stopwatch()..start();
  try {
    await body();
  } catch (error, stackTrace) {
    check(false, '$name threw: $error\n$stackTrace');
  }
  io.stdout.writeln('  (${watch.elapsed.inSeconds}s)');
}

/// Edits [path], tells the plugin, and waits for its check to finish.
Future<void> edit(String path, String Function(String text) change) async {
  final target = io.File(file(path));
  target.writeAsStringSync(change(target.readAsStringSync()));
  context.workspace.changed([path]);
  await Future<void>.delayed(const Duration(milliseconds: 1500));
}

Future<void> main(List<String> args) async {
  final source = args.firstWhere(
    (arg) => !arg.startsWith('--'),
    orElse: () => '',
  );
  if (source.isEmpty) {
    io.stderr.writeln('Usage: run.dart <app> [--builds] [--flutter <sdk>]');
    io.exit(64);
  }
  final builds = args.contains('--builds');
  final flutterIndex = args.indexOf('--flutter');
  final flutter = switch (flutterIndex) {
    -1 => p.join(io.Platform.environment['HOME'] ?? '', 'fvm/versions/stable'),
    final index => args[index + 1],
  };

  final scratch = await io.Directory.systemTemp.createTemp('shorebird_e2e_');
  app = p.join(scratch.path, p.basename(source));
  final copied = await io.Process.run('rsync', [
    '-a',
    '--exclude',
    'build',
    '--exclude',
    '.dart_tool',
    '--exclude',
    '.gradle',
    '--exclude',
    'Pods',
    '$source/',
    '$app/',
  ]);
  if (copied.exitCode != 0) {
    io.stderr.writeln(copied.stderr);
    io.exit(1);
  }
  for (final command in [
    ['init', '-q', '-b', 'main'],
    ['add', '-A'],
    ['-c', 'commit.gpgsign=false', 'commit', '-q', '-m', 'Release 1.0.0+1'],
    ['-c', 'tag.gpgsign=false', 'tag', 'v1.0.0+1'],
  ]) {
    await io.Process.run(
      'git',
      [
        '-c',
        'user.name=E2E',
        '-c',
        'user.email=e2e@example.com',
        ...command,
      ],
      workingDirectory: app,
    );
  }
  await io.Process.run(p.join(flutter, 'bin', 'flutter'), ['pub', 'get'],
      workingDirectory: app);
  io.stdout.writeln('App copy: $app');

  context = FakeContext(
    workspace_: app,
    storage: p.join(scratch.path, 'storage'),
    flutter: flutter,
  );
  plugin = ShorebirdPlugin();

  await scenario('activate', () async {
    final watch = Stopwatch()..start();
    await plugin.onActivate(context);
    check(
      watch.elapsedMilliseconds < 3000,
      'activation answers quickly (${watch.elapsedMilliseconds} ms)',
    );
    check(
      context.commands.callbacks.keys.toSet().containsAll(
            shorebirdCommandTitles.keys,
          ),
      'every command is registered',
    );
    await waitFor(() => controller.projects.isNotEmpty, 'the app');
    await waitFor(() => context.statusBar.visible, 'the status bar');
    check(controller.active?.root == app, 'the copy is the active app');
    check(controller.active?.isInitialized ?? false, 'Shorebird is set up');
    check(
        controller.account != null, 'signed in (${controller.account?.label})');
    check(
      (controller.cli.environment['ANDROID_HOME'] ?? '').isNotEmpty ||
          (io.Platform.environment['ANDROID_HOME'] ?? '').isNotEmpty,
      'Shorebird gets an Android SDK',
    );
  });

  await scenario('the status bar before a release to compare with', () async {
    check(context.statusBar.text == '', 'no text yet');
    check(
      context.statusBar.tooltip?.contains('No release to compare with') ??
          false,
      'the tooltip says why',
    );
    check(diagnostics(collectionConfig).values.every((list) => list.isEmpty),
        'no shorebird.yaml or pubspec.yaml problems');
  });

  await scenario('the menu shows the next setup step', () async {
    context.window.onQuickPick = (items, placeholder) => null;
    await context.commands.executeCommand(cmdMenu);
    check(shownContains('First release (Next)', kind: 'pick'),
        'First release is next');
  });

  await scenario('Get Started opens where the menu was clicked', () async {
    const click = {'x': 900, 'y': 700};
    context.window
      ..pickPositions.clear()
      ..onQuickPick = (items, placeholder) => switch (placeholder) {
            'Shorebird' when context.window.pickPositions.length == 1 =>
              items.firstWhere((item) => item.label == 'Get Started'),
            _ => null,
          };
    await context.commands.executeCommand(cmdMenu, {'position': click});
    final positions = context.window.pickPositions;
    check(positions.length == 2, 'the menu, then Get Started');
    check(
      positions.every((position) =>
          position?['x'] == click['x'] && position?['y'] == click['y']),
      'both open at the click: $positions',
    );
  });

  await scenario('Get Started shows steps 1 to 3 done', () async {
    context.window.onQuickPick = (items, placeholder) => null;
    await context.commands.executeCommand(cmdGetStarted);
    for (final step in ['1. Install', '2. Sign in', '3. Add to your app']) {
      check(shownContains(step, kind: 'pick'), '$step listed');
    }
    final pickText =
        context.window.shown.firstWhere((shown) => shown.kind == 'pick').text;
    check(pickText.contains('Install Shorebird (Done)'), 'Install is done');
    check(pickText.contains('Add to your app (Done)'), 'Add to app is done');
    check(pickText.contains('First release (Next)'), 'release is next');
  });

  await scenario('a config problem shows on its line', () async {
    await edit('shorebird.yaml', (text) => '$text\nautoupdate: false\n');
    final problems = diagnosticsOn(collectionConfig, 'shorebird.yaml');
    check(
      problems.any((problem) => problem.message.contains('auto_update')),
      'the mistyped key, with the one it meant',
    );
    await edit(
      'shorebird.yaml',
      (text) => text.replaceFirst('\nautoupdate: false\n', ''),
    );
    check(diagnosticsOn(collectionConfig, 'shorebird.yaml').isEmpty,
        'cleared once fixed');
  });

  await scenario('doctor', () async {
    await context.commands.executeCommand(cmdDoctor);
    check(shownContains('Shorebird found', kind: 'message'),
        'doctor says what it found');
  });

  await scenario('compare with the release tag, from a click', () async {
    const click = {'x': 640, 'y': 880};
    context.window
      ..pickPositions.clear()
      ..onQuickPick = pick({
        'Compare the code with release': '1.0.0+1',
        'was built from': 'v1.0.0+1',
        'Shorebird': 'Compare with Release…',
      })
      ..onInput = (prompt, value) => '1.0.0+1';
    await context.commands.executeCommand(cmdMenu, {'position': click});
    check(shownContains('A patch can ship this code', kind: 'message'),
        'patchable right after the tag');
    final positions = context.window.pickPositions;
    check(
      positions.length >= 2 &&
          positions.every((position) =>
              position?['x'] == click['x'] && position?['y'] == click['y']),
      'the menu and its submenus open at the click: $positions',
    );
    check(context.statusBar.text == 'Patchable', 'status: Patchable');
  });

  await scenario('a Dart change stays patchable', () async {
    await edit('lib/main.dart', (text) => '$text\n// e2e: a Dart change\n');
    check(context.statusBar.text == 'Patchable', 'still Patchable');
  });

  await scenario('a native change needs a release, on its file', () async {
    final sends = context.languages.sends;
    await edit(
      'android/app/build.gradle.kts',
      (text) => '$text\n// e2e: a native change\n',
    );
    check(context.statusBar.text == 'Needs release', 'status: Needs release');
    check(
      diagnosticsOn(collectionPatch, 'android/app/build.gradle.kts').isNotEmpty,
      'a warning on build.gradle.kts',
    );
    check(context.languages.sends - sends <= 2,
        'only the changed file is sent (${context.languages.sends - sends})');
    await edit(
      'android/app/build.gradle.kts',
      (text) => text.replaceFirst('\n// e2e: a native change\n', ''),
    );
    check(context.statusBar.text == 'Patchable', 'Patchable once undone');
    check(
      diagnosticsOn(collectionPatch, 'android/app/build.gradle.kts').isEmpty,
      'the warning is cleared',
    );
  });

  await scenario('a plugin with native code needs a release', () async {
    final pubspec = io.File(file('pubspec.yaml')).readAsStringSync();
    final lock = io.File(file('pubspec.lock')).readAsStringSync();
    final added = await io.Process.run(
      p.join(flutter, 'bin', 'flutter'),
      ['pub', 'add', 'url_launcher'],
      workingDirectory: app,
    );
    check(added.exitCode == 0, 'flutter pub add url_launcher');
    context.workspace.changed(
      ['pubspec.yaml', 'pubspec.lock', '.flutter-plugins-dependencies'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    check(context.statusBar.text == 'Needs release', 'status: Needs release');
    final onPubspec = diagnosticsOn(collectionPatch, 'pubspec.yaml');
    check(
      onPubspec
          .any((diagnostic) => diagnostic.message.contains('url_launcher')),
      'url_launcher marked in pubspec.yaml',
    );
    check(
      !(context.statusBar.tooltip?.contains('url_launcher_web') ?? true),
      'web-only plugins left out',
    );

    io.File(file('pubspec.yaml')).writeAsStringSync(pubspec);
    io.File(file('pubspec.lock')).writeAsStringSync(lock);
    await io.Process.run(p.join(flutter, 'bin', 'flutter'), ['pub', 'get'],
        workingDirectory: app);
    context.workspace.changed(
      ['pubspec.yaml', 'pubspec.lock', '.flutter-plugins-dependencies'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    check(context.statusBar.text == 'Patchable', 'Patchable once removed');
  });

  await scenario('show changes lists nothing when patchable', () async {
    await context.commands.executeCommand(cmdShowChanges);
    check(shownContains('Nothing a patch cares about', kind: 'message'),
        'says nothing changed');
  });

  await scenario('a Flutter run shows the debug tip once', () async {
    const event = LumideLaunchEvent(
      providerId: 'lumide_flutter.flutter',
      kind: LumideLaunchKind.debug,
      configurationId: 'main',
    );
    context.launch.start(event);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    check(shownContains("don't get patches", kind: 'message'), 'the tip shows');
    forget();
    context.launch.start(event);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    check(!shownContains("don't get patches"), 'only once');
  });

  await scenario('flavors: none here', () async {
    await context.commands.executeCommand(cmdChooseFlavor);
    check(shownContains('no flavors', kind: 'message'), 'says so');
  });

  await scenario('the template creates a Flutter app', () async {
    final parent = p.join(scratch.path, 'new');
    io.Directory(parent).createSync();
    final configured = controller.cli.configuredPath;
    // A missing Shorebird keeps the template from creating a Shorebird app
    // on the account: only flutter create runs.
    controller.cli.configuredPath = '/nowhere/shorebird';
    await controller.cli.locate();
    final handler = context.projects.handlers[ProjectTemplate.id];
    final created = await handler?.call(
      LumideProjectCreateRequest(
        templateId: ProjectTemplate.id,
        name: 'e2e_app',
        parent: parent,
        path: p.join(parent, 'e2e_app'),
        values: const {
          'platforms': ['android', 'ios'],
          'org': 'com.example',
        },
      ),
    );
    check(created?.openFiles.contains('lib/main.dart') ?? false,
        'opens lib/main.dart');
    check(io.File(p.join(parent, 'e2e_app', 'lib', 'main.dart')).existsSync(),
        'the app exists');
    check(!io.Directory(p.join(parent, 'e2e_app', 'web')).existsSync(),
        'only the platforms asked for');
    final pubspecFile = io.File(p.join(parent, 'e2e_app', 'pubspec.yaml'));
    check(pubspecFile.readAsStringSync().contains('shorebird_code_push:'),
        'shorebird_code_push is added');
    final mainSource = io.File(p.join(parent, 'e2e_app', 'lib', 'main.dart'))
        .readAsStringSync();
    check(
      mainSource.contains('class CodePushCard') &&
          mainSource.contains('shorebird_code_push.dart'),
      'main.dart shows the patch and checks for one',
    );
    final analyzed = await io.Process.run(
      'flutter',
      ['analyze', 'lib'],
      workingDirectory: p.join(parent, 'e2e_app'),
    );
    check(analyzed.exitCode == 0, 'the app analyzes clean: ${analyzed.stdout}');

    controller.cli.configuredPath = configured;
    final executable = await controller.cli.locate();
    final shorebirdDart = switch (executable) {
      final executable? => ShorebirdFlutter.resolve(executable)?.dart,
      null => null,
    };
    if (executable != null && shorebirdDart != null) {
      ProjectTemplate.fitShorebirdDart(
        p.join(parent, 'e2e_app'),
        executable,
      );
      check(
        Pubspec.parse(pubspecFile.readAsStringSync()).allowsDart(shorebirdDart),
        "the app's Dart allows Shorebird's Dart $shorebirdDart",
      );
    }
  });

  await scenario('preview runs in a terminal with the right flags', () async {
    final (releases, _) = await controller.releases.list(
      controller.active ?? ShorebirdProject(app),
      refresh: true,
    );
    if (releases == null || releases.isEmpty) {
      io.stdout.writeln('  (no release yet: checked after the build)');
      return;
    }
    await previewScenario();
  });

  await patchTrackScenarios();

  if (builds) {
    final onlyIndex = args.indexOf('--only');
    if (onlyIndex >= 0) {
      only = args[onlyIndex + 1];
    }
    buildsRunning = true;
    await buildScenarios();
    buildsRunning = false;
  }

  await scenario('every toast is short enough to read', () async {
    final long = [
      for (final shown in context.window.shown)
        if (shown.kind.startsWith('message ') && !Notices.fitsToast(shown.text))
          shown.text,
    ];
    check(long.isEmpty, 'toasts fit: $long');
  });

  await scenario('deactivate', () async {
    await plugin.onDeactivate();
    check(!context.statusBar.visible, 'the status bar item is gone');
    check(
      diagnostics(collectionPatch).isEmpty &&
          diagnostics(collectionConfig).isEmpty,
      'diagnostics cleared',
    );
  });

  io.stdout.writeln('\n${checks - failures.length}/$checks checks passed.');
  for (final failure in failures) {
    io.stdout.writeln('FAILED: $failure');
  }
  io.stdout.writeln('Shell commands run: ${context.shell.commands.length}');
  io.stdout.writeln('Output channel:\n${context.window.output}');
  io.exit(switch (failures.isEmpty) {
    true => 0,
    false => 1,
  });
}

Future<void> previewScenario() async {
  context.window.onQuickPick = pick({
    'Preview release': released,
    'Preview on': 'Android',
    'With the patch on': 'staging',
  });
  context.window.onConfirm = (_) => true;
  final before = context.window.terminals.length;
  await context.commands.executeCommand(cmdPreview);
  final sent = context.window.terminals.skip(before).join('\n');
  check(sent.contains('preview --release-version $released'), 'the release');
  check(sent.contains('--platform android'), 'the platform');
  check(sent.contains('--track staging'), 'the track');
}

/// Build scenarios to run: all, or those whose name contains `--only`.
String? only;
var buildsRunning = false;

bool wanted(String name) => only == null || name.contains(only ?? '');

Future<void> buildScenarios() async {
  if (!wanted('release for Android')) {
    buildsRunning = false;
    await scenario('compare with the latest release', () async {
      final (releases, _) = await controller.releases.list(
        controller.active ?? ShorebirdProject(app),
        refresh: true,
      );
      released = releases?.firstOrNull?.version ?? released;
      context.window
        ..onQuickPick = pick({
          'Compare the code with release': released,
          'was built from': 'The code as it is now',
        })
        ..onInput = (prompt, value) => released;
      await context.commands.executeCommand(cmdCompare);
      check(context.statusBar.text == 'Patchable', 'compared with $released');
    });
    buildsRunning = true;
  }
  await scenario('release for Android (a real build)', () async {
    context.window
      ..onQuickPick = pick({'Release for': 'Android'})
      ..onConfirm = (message) =>
          message.startsWith('Release ') ||
          message.contains('asks for Dart') ||
          message.contains('is already released');
    await context.commands.executeCommand(cmdRelease);
    released = controller.active?.pubspec.version ?? released;
    io.stdout.writeln('  (released $released)');
    check(
      shownContains('asks for Dart', kind: 'confirm'),
      "a Dart constraint Shorebird's Flutter can't meet is caught first",
    );
    check(shownContains('Release $released is on Shorebird', kind: 'message'),
        'released');
    check(
      shownContains("Shorebird's latest Flutter", kind: 'confirm') ||
          shownContains('as in Lumide', kind: 'confirm'),
      'the confirmation says which Flutter builds it',
    );
    final appId = controller.active?.yaml.appId ?? '';
    check(
      controller.store.active(app, appId)?.version == released &&
          controller.store.active(app, appId)?.source ==
              BaselineSource.lumideRelease,
      'the release becomes the baseline',
    );
    check(context.statusBar.text == 'Patchable', 'status: Patchable');
  });

  await scenario('preview after the release', previewScenario);

  await scenario('the menu shows First patch next', () async {
    context.window.onQuickPick = (items, placeholder) => null;
    await context.commands.executeCommand(cmdMenu);
    check(shownContains('First patch (Next)', kind: 'pick'), 'patch is next');
  });

  await scenario('check a patch (a real dry run)', () async {
    context.window.onQuickPick = pick({'Check a patch': released});
    await context.commands.executeCommand(cmdCheckPatch);
    check(shownContains('nothing blocks a patch'), 'nothing blocks it');
  });

  await scenario('patch to staging (a real patch)', () async {
    context.window
      ..onQuickPick = pick({
        'Patch release': released,
        'Publish the patch to': 'staging',
      })
      ..onConfirm = (message) =>
          message.startsWith('Patch release') ||
          message.contains('asks for Dart');
    await context.commands.executeCommand(cmdPatch);
    check(
      shownContains('for $released is on staging', kind: 'message'),
      'patched to staging',
    );
    check(controller.store.flag(app, flagPatched), 'First patch is done');
  });

  await scenario(
      'a change that leaves the build alone patches, and is '
      'adopted', () async {
    await edit(
      'android/app/src/main/AndroidManifest.xml',
      (text) => text.replaceFirst(
        '<application',
        '<!-- e2e: a comment -->\n    <application',
      ),
    );
    check(context.statusBar.text == 'Needs release', 'flagged at first');
    context.window
      ..onQuickPick = pick({
        'Patch release': released,
        'Publish the patch to': 'staging',
      })
      ..onConfirm = (message) =>
          message.startsWith('Patch release') ||
          message.contains('asks for Dart');
    await context.commands.executeCommand(cmdPatch);
    check(shownContains('is on staging', kind: 'message'),
        'Shorebird patches it: the build is the same');
    check(context.statusBar.text == 'Patchable',
        'Patchable again: the comment is adopted');
  });

  await scenario('a native change stops the patch', () async {
    await edit(
      'android/app/src/main/kotlin/com/example/shorebird_playground/'
      'MainActivity.kt',
      (text) => text.replaceFirst(
        'class MainActivity : FlutterActivity()',
        'class MainActivity : FlutterActivity() {\n'
            '    override fun onCreate(state: android.os.Bundle?) {\n'
            '        super.onCreate(state)\n'
            '        android.util.Log.d("e2e", "a native change")\n'
            '    }\n'
            '}',
      ),
    );
    check(context.statusBar.text == 'Needs release', 'status first');
    var askedAnyway = false;
    context.window
      ..onQuickPick = pick({
        'Patch release': released,
        'Publish the patch to': 'staging',
      })
      ..onConfirm = (message) {
        if (message.contains('Patch anyway')) {
          askedAnyway = true;
          return false;
        }
        return message.startsWith('Patch release') ||
            message.contains('asks for Dart');
      };
    await context.commands.executeCommand(cmdPatch);
    check(shownContains('may not ship in a patch', kind: 'confirm'),
        'the confirmation warns before building');
    check(
        askedAnyway, 'Shorebird stops it, and the plugin asks to patch anyway');
    check(context.statusBar.text == 'Needs release', 'still Needs release');
  });

  await scenario('Get Started is all done', () async {
    context.window.onQuickPick = (items, placeholder) => null;
    await context.commands.executeCommand(cmdGetStarted);
    check(shownContains('All set', kind: 'pick'), 'all set');
  });
}

/// Set Patch Track, Promote and Roll Back on a real patch, up to their
/// confirm, which says no: they change nothing on Shorebird.
Future<void> patchTrackScenarios() async {
  final project = controller.active ?? ShorebirdProject(app);
  final (releases, _) = await controller.releases.list(project, refresh: true);
  ShorebirdRelease? release;
  ShorebirdPatch? patch;
  for (final candidate in releases ?? const <ShorebirdRelease>[]) {
    final (patches, _) =
        await controller.patches.list(project, candidate.version);
    patch = patches?.where((patch) => !patch.isRolledBack).firstOrNull;
    if (patch != null) {
      release = candidate;
      break;
    }
  }
  if (release == null || patch == null) {
    io.stdout.writeln('  (no patch yet: the patch track scenarios skip)');
    return;
  }
  final version = release.version;
  final number = patch.number;
  final from = patch.track;
  final target = switch (from) {
    'stable' => 'staging',
    _ => 'stable',
  };
  final tracks = await controller.patches.tracks(project, refresh: true);

  await scenario('set patch track stops at its confirm', () async {
    final confirms = <String>[];
    context.window
      ..shown.clear()
      ..onQuickPick = pick({
        'Set the track of · $version': 'Patch $number',
        'Set the track of': version,
        'Move Patch $number to': target,
        'Roll out to': '100%',
      })
      ..onConfirm = (message) {
        confirms.add(message);
        return false;
      };
    await context.commands.executeCommand(cmdSetPatchTrack);
    check(
      confirms.any((message) => message
          .contains('Move Patch $number of $version from $from to $target')),
      'asks to move it: $confirms',
    );
    final trackPick = context.window.shown
        .where((shown) => shown.text.startsWith('Move Patch $number to'))
        .firstOrNull
        ?.text;
    check(
      trackPick != null &&
          !trackPick.contains(' $from ') &&
          tracks.every(
            (track) => track == from || trackPick.contains(track),
          ),
      "offers the app's tracks but its own: $trackPick, from $tracks",
    );
    check(!trackPick.toString().contains('beta') || tracks.contains('beta'),
        'no beta track the app lacks');
  });

  if (from != 'stable') {
    await scenario('promote takes the staged patch without asking', () async {
      await controller.store.setStagedPatch(
        project.root,
        (release: version, number: number, track: from),
      );
      final confirms = <String>[];
      context.window
        ..shown.clear()
        ..onQuickPick = pick({
          'Roll out to': '100%',
          'Shorebird': 'Never picked',
        })
        ..onConfirm = (message) {
          confirms.add(message);
          return false;
        };
      await context.commands.executeCommand(cmdPromotePatch);
      check(
        confirms.any((message) => message
            .contains('Move Patch $number of $version from $from to stable')),
        'asks to promote it: $confirms',
      );
      check(
        !context.window.shown.any((shown) =>
            shown.kind == 'pick' && shown.text.startsWith('Move to stable')),
        'no release or patch picker',
      );

      context.window.onQuickPick = (items, placeholder) => null;
      await context.commands.executeCommand(cmdMenu);
      check(shownContains('Promote Patch $number (To stable)', kind: 'pick'),
          'the menu offers promoting it');
      await controller.store.setStagedPatch(project.root, null);
    });
  }

  await scenario('raise patch rollout stops at its confirm', () async {
    final rollingOut = <(String, ShorebirdPatch)>[];
    for (final candidate in releases ?? const <ShorebirdRelease>[]) {
      final (patches, _) =
          await controller.patches.list(project, candidate.version);
      for (final patch in patches ?? const <ShorebirdPatch>[]) {
        if (patch.isRollingOut) {
          rollingOut.add((candidate.version, patch));
        }
      }
    }
    final confirms = <String>[];
    context.window
      ..shown.clear()
      ..onQuickPick = pick({
        if (rollingOut.firstOrNull case (final version, final patch)) ...{
          'Raise the rollout of · $version': 'Patch ${patch.number}',
          'Raise the rollout of': version,
        } else
          'Raise the rollout of': version,
        'Roll out to': '100%',
      })
      ..onConfirm = (message) {
        confirms.add(message);
        return false;
      };
    await context.commands.executeCommand(cmdRaisePatchRollout);

    if (rollingOut.firstOrNull case (final version, final patch)) {
      check(
        confirms.any((message) =>
            message.contains('Raise Patch ${patch.number} of $version from '
                '${patch.rolloutLabel} to 100%')),
        'asks to raise it: $confirms',
      );
      final percents = context.window.shown
          .where((shown) => shown.text.startsWith('Roll out to'))
          .firstOrNull
          ?.text;
      final offered = [
        for (final label in percents?.split(': ').last.split(' | ') ?? [])
          num.parse(label.replaceAll('%', '')),
      ];
      check(
        offered.isNotEmpty &&
            offered.every((percent) => percent > patch.rolloutPercentage),
        'offers only higher rollouts: $percents',
      );
      return;
    }
    check(confirms.isEmpty, 'nothing to confirm: $confirms');
    check(
      shownContains('No patch of $version is rolling out'),
      'says no patch is rolling out',
    );
  });

  await scenario('roll back stops at its confirm', () async {
    final confirms = <String>[];
    context.window
      ..shown.clear()
      ..onQuickPick = pick({
        'Roll back · $version': 'Patch $number',
        'Roll back': version,
      })
      ..onConfirm = (message) {
        confirms.add(message);
        return false;
      };
    await context.commands.executeCommand(cmdRollBackPatch);
    check(
      confirms.any((message) =>
          message.contains('Roll back Patch $number of $version on $from?')),
      'asks to roll it back: $confirms',
    );
  });
}
