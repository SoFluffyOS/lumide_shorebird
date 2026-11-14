import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/cli/shorebird_cli.dart';
import 'package:lumide_shorebird/src/cli/shorebird_result.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:path/path.dart' as p;

/// The `--flutter-version` a release uses, and how to say it.
typedef FlutterChoice = ({String? argument, String label});

/// Picks the Flutter a release builds with: the project's, not Shorebird's
/// latest, which `shorebird release` uses by default.
class FlutterVersionResolver {
  FlutterVersionResolver(this._context, this._cli);

  final LumideContext _context;
  final ShorebirdCli _cli;

  Future<FlutterChoice> resolve(ShorebirdProject project) async {
    final folders = {
      project.root,
      if (project.workspaceFolder case final folder?) folder,
    };
    for (final folder in folders) {
      for (final file in ['.fvmrc', p.join('.fvm', 'fvm_config.json')]) {
        if (io.File(p.join(folder, file)).existsSync()) {
          return (argument: 'fvm', label: "fvm's Flutter for this project");
        }
      }
    }

    final String version;
    try {
      final resolution = await _context.sdks.resolve(
        LumideSdkResolveRequest(
          kind: LumideSdkKind.flutter,
          workspacePath: project.workspaceFolder ?? project.root,
        ),
      );
      version = resolution?.installation.version ?? '';
    } catch (_) {
      return _latest;
    }
    if (version.isEmpty) {
      return _latest;
    }

    final supported = await _cli.run(
      ['flutter', 'versions', 'list'],
      workingDirectory: project.root,
    );
    if (supported case ShorebirdSuccess(:final data)) {
      final versions = switch (data['versions']) {
        final List versions => versions.map((version) => '$version').toSet(),
        _ => const <String>{},
      };
      if (versions.contains(version)) {
        return (argument: version, label: 'Flutter $version, as in Lumide');
      }
      return (
        argument: null,
        label: "Shorebird's latest Flutter: it has no build of Flutter "
            '$version, the one Lumide uses',
      );
    }
    return (argument: version, label: 'Flutter $version, as in Lumide');
  }

  static const FlutterChoice _latest = (
    argument: null,
    label: "Shorebird's latest Flutter",
  );
}
