import 'dart:math' as math;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_account.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/flows/setup_flows.dart';
import 'package:lumide_shorebird/src/shorebird_controller.dart';

/// New Project › Flutter › App with Shorebird: `flutter create`, then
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

    final ready = await _controller.cli.locate() != null &&
        ShorebirdAccount.read() != null;
    if (ready) {
      await _init(request);
    }
    return const LumideProjectCreation(openFiles: ['lib/main.dart']);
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
      await _controller.context.window.showMessage(
        "The app is created, but Shorebird isn't set up in it yet: "
        '${failure.fullMessage}\n\nFinish with Shorebird: Get Started.',
        title: pluginName,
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
