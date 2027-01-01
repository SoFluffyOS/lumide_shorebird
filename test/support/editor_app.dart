import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/e2e/fake_context.dart';
import 'git_repo.dart';

/// An app with a release, open in Lumide, with a `shorebird` that answers
/// what a test gives it. Needs a Unix shell.
class EditorApp {
  EditorApp._(this.folder, this.context, this.controller, this.project);

  /// The app, in `app`, with [files], committed and tagged as [version].
  static Future<EditorApp> open({
    required String version,
    required Map<String, String> files,
  }) async {
    final folder = await ScratchProject.create();
    for (final MapEntry(key: path, value: text) in files.entries) {
      folder.write('app/$path', text);
    }
    await folder.commit('release');
    await folder.run(['tag', 'v$version']);

    final root = p.join(folder.root, 'app');
    final context = FakeContext(workspace_: root, storage: folder.root);
    final controller = _SignedInController(
      context,
      store: BaselineStore(p.join(folder.root, 'store.json')),
      log: (_) {},
    );
    final project = ShorebirdProject(root);
    controller
      ..projects[root] = project
      ..active = project;
    return EditorApp._(folder, context, controller, project);
  }

  final ScratchProject folder;
  final FakeContext context;
  final ShorebirdController controller;
  final ShorebirdProject project;

  /// Makes `shorebird` print the first of [answers] whose key, a shell
  /// pattern, matches its arguments.
  void answer(Map<String, String> answers) {
    final script = p.join(folder.root, 'bin', 'shorebird');
    folder.write(
        'bin/shorebird',
        [
          '#!/bin/sh',
          r'case "$*" in',
          for (final MapEntry(key: pattern, value: json) in answers.entries)
            "  $pattern) echo '$json' ;;",
          'esac',
          '',
        ].join('\n'));
    io.Process.runSync('chmod', ['+x', script]);
    controller.cli.configuredPath = script;
  }

  /// Compares the code with the release, from its tag.
  Future<void> compareWithTag(String version) =>
      controller.patchability.baselineFromRef(
        project,
        appId: 'abc',
        version: version,
        ref: 'v$version',
      );

  /// Waits until the status bar's tooltip matches.
  Future<void> tooltip(Matcher matcher) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (!matcher.matches(context.statusBar.tooltip, {}) &&
        DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(context.statusBar.tooltip, matcher);
  }

  /// The notes on files a patch can't ship.
  List<String> get notes => [
        for (final list
            in (context.languages.diagnostics[collectionPatch] ?? const {})
                .values)
          for (final diagnostic in list) diagnostic.message,
      ];

  Future<void> dispose() async {
    await controller.dispose();
    folder.dispose();
  }
}

/// Signed in, whoever runs the tests.
class _SignedInController extends ShorebirdController {
  _SignedInController(super.context, {required super.store, required super.log})
      : super() {
    account = const ShorebirdAccount(fromToken: true);
  }

  @override
  Future<bool> ensureReady({bool needsAccount = true}) async =>
      await cli.locate() != null;
}
