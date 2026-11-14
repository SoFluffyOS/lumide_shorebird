import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/project/shorebird_yaml.dart';
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

/// What the plugin needs from a project's `pubspec.yaml`.
class Pubspec {
  const Pubspec({
    this.name,
    this.version,
    this.isFlutter = false,
    this.assets = const [],
    this.fonts = const [],
    this.dependencyLines = const {},
    this.problems = const [],
  });

  final String? name;

  /// `version`, such as `1.2.0+5`: the release version Shorebird uses.
  final String? version;

  /// Whether it depends on Flutter.
  final bool isFlutter;

  /// `flutter › assets` paths; a path ending in `/` is a folder.
  final List<String> assets;

  /// `flutter › fonts` asset paths.
  final List<String> fonts;

  /// The zero-based line of each dependency, for diagnostics.
  final Map<String, int> dependencyLines;

  /// Shorebird's problems with it: shorebird.yaml missing from the assets.
  final List<LumideDiagnostic> problems;

  static Pubspec parse(String source, {bool expectShorebirdAsset = false}) {
    final YamlNode root;
    try {
      root = loadYamlNode(source);
    } on YamlException {
      return const Pubspec();
    }
    if (root is! YamlMap) {
      return const Pubspec();
    }

    final flutter = root.nodes['flutter'];
    final assets = <String>[];
    if (flutter case final YamlMap flutter) {
      if (flutter.nodes['assets'] case final YamlList list) {
        for (final entry in list.nodes) {
          switch (entry.value) {
            case final String path:
              assets.add(path);
            case {'path': final String path}:
              assets.add(path);
          }
        }
      }
    }

    final fonts = <String>[];
    if (flutter case final YamlMap flutter) {
      if (flutter.nodes['fonts'] case final YamlList families) {
        for (final family in families.value) {
          if (family case {'fonts': final List faces}) {
            for (final face in faces) {
              if (face case {'asset': final String asset}) {
                fonts.add(asset);
              }
            }
          }
        }
      }
    }

    final dependencyLines = <String, int>{};
    for (final section in ['dependencies', 'dev_dependencies']) {
      if (root.nodes[section] case final YamlMap dependencies) {
        for (final key in dependencies.nodes.keys.whereType<YamlScalar>()) {
          dependencyLines['${key.value}'] = key.span.start.line;
        }
      }
    }

    final hasShorebirdAsset = assets.contains('shorebird.yaml');
    final problems = <LumideDiagnostic>[
      if (expectShorebirdAsset && !hasShorebirdAsset)
        diagnosticAt(
          'Add shorebird.yaml to flutter › assets: the app reads its '
          'Shorebird app ID from it.',
          switch (flutter) {
            final YamlMap flutter => switch (flutter.nodes['assets']) {
                final assets? => assets.span,
                null => _keySpan(root, 'flutter') ?? root.span,
              },
            _ => _firstLine(root),
          },
        ),
    ];

    final dependencies = root.nodes['dependencies'];
    return Pubspec(
      name: switch (root.nodes['name']?.value) {
        final String name => name,
        _ => null,
      },
      version: switch (root.nodes['version']?.value) {
        final String version => version,
        final Object version => '$version',
        null => null,
      },
      isFlutter: switch (dependencies) {
        final YamlMap map => map.containsKey('flutter'),
        _ => false,
      },
      assets: assets,
      fonts: fonts,
      dependencyLines: dependencyLines,
      problems: problems,
    );
  }

  static SourceSpan? _keySpan(YamlMap map, String name) {
    for (final key in map.nodes.keys.whereType<YamlScalar>()) {
      if (key.value == name) {
        return key.span;
      }
    }
    return null;
  }

  static SourceSpan _firstLine(YamlMap root) {
    for (final key in root.nodes.keys.whereType<YamlScalar>()) {
      return key.span;
    }
    return root.span;
  }
}
