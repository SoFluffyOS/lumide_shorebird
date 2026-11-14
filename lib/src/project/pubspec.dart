import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/project/shorebird_yaml.dart';
import 'package:pub_semver/pub_semver.dart';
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
    this.dartConstraint,
    this.dartConstraintSpan,
    this.versionSpan,
  });

  /// Where [version] is in the file, to bump it.
  final SourceSpan? versionSpan;

  /// The version after [version]: the build number plus one, such as
  /// `1.2.0+6` after `1.2.0+5`, or the patch version plus one without a
  /// build number. Null when [version] isn't one.
  static String? nextVersion(String version) {
    final Version parsed;
    try {
      parsed = Version.parse(version);
    } on FormatException {
      return null;
    }
    final build = parsed.build;
    if (build.length == 1 && build.single is int) {
      return '${parsed.major}.${parsed.minor}.${parsed.patch}'
          '${switch (parsed.preRelease) {
        [] => '',
        final pre => '-${pre.join('.')}',
      }}'
          '+${(build.single as int) + 1}';
    }
    return parsed.nextPatch.toString();
  }

  /// [source] with its version set to [version]; null without a version.
  String? withVersion(String source, String version) {
    final span = versionSpan;
    if (span == null) {
      return null;
    }
    return source.replaceRange(span.start.offset, span.end.offset, version);
  }

  /// `environment › sdk`, such as `^3.14.0`.
  final String? dartConstraint;

  /// Where [dartConstraint] is in the file, to rewrite it.
  final SourceSpan? dartConstraintSpan;

  /// Whether [dartConstraint] allows Dart [version]; true when either
  /// can't be read.
  bool allowsDart(String version) {
    final constraint = dartConstraint;
    if (constraint == null) {
      return true;
    }
    try {
      return VersionConstraint.parse(constraint).allows(Version.parse(version));
    } on FormatException {
      return true;
    }
  }

  /// [source] with `environment › sdk` set to `^<major>.<minor>.0` of Dart
  /// [version]; null when it has no such line.
  String? withDartFloor(String source, String version) {
    final span = dartConstraintSpan;
    final Version parsed;
    try {
      parsed = Version.parse(version);
    } on FormatException {
      return null;
    }
    if (span == null) {
      return null;
    }
    final floor = '^${parsed.major}.${parsed.minor}.0';
    final quoted = switch (span.text.trimLeft()) {
      final text when text.startsWith("'") => "'$floor'",
      final text when text.startsWith('"') => '"$floor"',
      _ => floor,
    };
    return source.replaceRange(span.start.offset, span.end.offset, quoted);
  }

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
    final sdkNode = switch (root.nodes['environment']) {
      final YamlMap environment => environment.nodes['sdk'],
      _ => null,
    };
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
      dartConstraint: switch (sdkNode?.value) {
        final String constraint => constraint,
        _ => null,
      },
      dartConstraintSpan: sdkNode?.span,
      versionSpan: root.nodes['version']?.span,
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
