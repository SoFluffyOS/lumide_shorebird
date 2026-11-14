import 'dart:convert';
import 'dart:io' as io;

import 'package:lumide_shorebird/src/project/build_profile.dart';
import 'package:lumide_shorebird/src/project/pubspec.dart';
import 'package:lumide_shorebird/src/project/shorebird_yaml.dart';
import 'package:path/path.dart' as p;

/// A Flutter app with a `shorebird.yaml`, or one that could have one.
class ShorebirdProject {
  ShorebirdProject(this.root, {this.workspaceFolder}) {
    reload();
  }

  /// The folder with `pubspec.yaml`, absolute.
  final String root;

  /// The workspace folder it is in.
  final String? workspaceFolder;

  late ShorebirdYaml yaml;
  late Pubspec pubspec;

  /// Whether `shorebird init` ran here.
  bool get isInitialized => io.File(yamlPath).existsSync();

  String get yamlPath => p.join(root, 'shorebird.yaml');
  String get pubspecPath => p.join(root, 'pubspec.yaml');
  String get lockPath => p.join(root, 'pubspec.lock');

  String get name => pubspec.name ?? p.basename(root);

  /// The platforms the project has a folder for.
  List<String> get platforms => [
        for (final platform in ['android', 'ios', 'macos', 'linux', 'windows'])
          if (io.Directory(p.join(root, platform)).existsSync()) platform,
      ];

  /// Whether [root] is a Flutter app Shorebird can be set up in: a Flutter
  /// pubspec, `lib/main.dart`, and an Android or iOS folder.
  static bool isFlutterApp(String root) {
    final pubspec = p.join(root, 'pubspec.yaml');
    if (!io.File(p.join(root, 'lib', 'main.dart')).existsSync()) {
      return false;
    }
    final hasMobile = ['android', 'ios'].any(
      (platform) => io.Directory(p.join(root, platform)).existsSync(),
    );
    return hasMobile && Pubspec.parse(_read(pubspec) ?? '').isFlutter;
  }

  /// Reads `shorebird.yaml` and `pubspec.yaml` again.
  void reload() {
    yaml = switch (_read(yamlPath)) {
      final source? => ShorebirdYaml.parse(source),
      null => const ShorebirdYaml(),
    };
    pubspec = Pubspec.parse(
      _read(pubspecPath) ?? '',
      expectShorebirdAsset: isInitialized,
    );
  }

  /// The run configurations' builds, [BuildProfile.standard] first.
  List<BuildProfile> profiles() =>
      BuildProfile.read(root, workspaceFolder: workspaceFolder);

  static String? _read(String path) {
    try {
      final file = io.File(path);
      if (!file.existsSync()) {
        return null;
      }
      return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    } on io.FileSystemException {
      return null;
    }
  }
}
