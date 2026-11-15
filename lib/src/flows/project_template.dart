import 'dart:io' as io;
import 'dart:math' as math;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/cli/shorebird_flutter.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/flows/setup_flows.dart';
import 'package:lumide_shorebird/src/flows/template_main.dart';
import 'package:lumide_shorebird/src/project/pubspec.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';
import 'package:path/path.dart' as p;

/// New Project › Flutter › App with Shorebird: `flutter create`, with the
/// Dart version Shorebird's Flutter has, `shorebird_code_push` and a
/// counter that shows its patch and checks for a new one, then
/// `shorebird init` when Shorebird is installed and signed in. Otherwise
/// the app opens with Get Started waiting in the status bar.
class ProjectTemplate {
  ProjectTemplate(this._controller, this._setup);

  static const id = 'shorebird.app';

  final ShorebirdController _controller;
  final SetupFlows _setup;

  void register() => _controller.context.projects.onCreate(id, create);

  Future<LumideProjectCreation> create(
    LumideProjectCreateRequest request,
  ) async {
    final context = _controller.context;
    final platforms = request.choices('platforms');
    final org = request.text('org').trim();

    final created = await context.sdks.run(
      LumideSdkResolveRequest(
        kind: LumideSdkKind.flutter,
        workspacePath: request.parent,
      ),
      [
        'create',
        if (platforms.isNotEmpty) ...['--platforms', platforms.join(',')],
        if (org.isNotEmpty) ...['--org', org],
        '--project-name',
        request.packageName,
        request.name,
      ],
      workingDirectory: request.parent,
    );
    if (created.exitCode != 0) {
      throw Exception(_lastLines(created));
    }

    final executable = await _controller.cli.locate();
    if (executable != null) {
      fitShorebirdDart(request.path, executable);
    }
    await _addUpdater(request);

    if (executable != null && ShorebirdAccount.read() != null) {
      await _init(request);
    }
    return const LumideProjectCreation(openFiles: ['lib/main.dart']);
  }

  /// Lowers the app's Dart constraint to the Dart of Shorebird's Flutter,
  /// when the Flutter that created it is newer, so its first release
  /// builds.
  static void fitShorebirdDart(String path, String executable) {
    final dart = ShorebirdFlutter.resolve(executable)?.dart;
    if (dart == null) {
      return;
    }

    final file = io.File(p.join(path, 'pubspec.yaml'));
    try {
      final source = file.readAsStringSync();
      final pubspec = Pubspec.parse(source);
      if (pubspec.allowsDart(dart)) {
        return;
      }
      if (pubspec.withDartFloor(source, dart) case final lowered?) {
        file.writeAsStringSync(lowered);
      }
    } on io.FileSystemException {
      return;
    }
  }

  /// Adds `shorebird_code_push`, so the app can check for patches from its
  /// code. Offline, the app is still made: In-app updates adds it later.
  Future<void> _addUpdater(LumideProjectCreateRequest request) async {
    final added = await _controller.context.sdks.run(
      LumideSdkResolveRequest(
        kind: LumideSdkKind.flutter,
        workspacePath: request.path,
      ),
      ['pub', 'add', 'shorebird_code_push'],
      workingDirectory: request.path,
    );
    if (added.exitCode != 0) {
      _controller.log(
        "Couldn't add shorebird_code_push to ${request.name}: "
        '${_lastLines(added)}',
      );
      return;
    }

    writeCodePushMain(request.path);
  }

  /// Writes the template's `lib/main.dart`, which shows the patch the app
  /// runs and checks for a new one, over `flutter create`'s counter, with
  /// the Material import that Flutter wrote.
  static void writeCodePushMain(String path) {
    final file = io.File(p.join(path, 'lib', 'main.dart'));
    try {
      final created = file.readAsStringSync();
      file.writeAsStringSync(templateMain(materialImportOf(created)));
    } on io.FileSystemException {
      return;
    }
  }

  /// Creates the app on Shorebird. A failure leaves a working Flutter app,
  /// which Get Started can finish setting up.
  Future<void> _init(LumideProjectCreateRequest request) async {
    final orgId = await _setup.pickOrganization(request.path, request.name);
    if (orgId == SetupFlows.noOrganization) {
      return;
    }

    final result = await _controller.cli.run(
      [
        'init',
        '--display-name',
        request.name,
        if (orgId != null) ...['--org-id', orgId],
      ],
      workingDirectory: request.path,
    );
    if (result case final ShorebirdFailure failure) {
      await _controller.notices.say(
        "The app is created, but Shorebird isn't set up in it yet: "
        '${failure.fullMessage}\n\nFinish with Shorebird: Get Started.',
        type: MessageType.warning,
      );
    }
  }

  static String _lastLines(ProcessResult result) {
    final text = switch (result.stderr.trim()) {
      '' => result.stdout.trim(),
      final stderr => stderr,
    };
    if (text.isEmpty) {
      return 'flutter create exited with ${result.exitCode}.';
    }
    final lines = text.split('\n');
    return lines.sublist(math.max(0, lines.length - 4)).join('\n');
  }
}
