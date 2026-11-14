import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// How the app is built: the flavor, entry point and dart-defines a
/// release and its patches must share.
class BuildProfile {
  const BuildProfile({
    required this.name,
    this.flavor,
    this.target,
    this.dartDefines = const [],
    this.dartDefineFiles = const [],
  });

  /// The default build: no flavor, `lib/main.dart`, no dart-defines.
  static const standard = BuildProfile(name: 'Default');

  /// The run configuration's name, or "Default".
  final String name;
  final String? flavor;

  /// The entry point, relative to the project.
  final String? target;

  /// `KEY=VALUE` pairs.
  final List<String> dartDefines;
  final List<String> dartDefineFiles;

  /// The flags `shorebird release` and `shorebird patch` take for it.
  List<String> get arguments => [
        if (flavor case final flavor?) ...['--flavor', flavor],
        if (target case final target?) ...['--target', target],
        for (final define in dartDefines) '--dart-define=$define',
        for (final file in dartDefineFiles) '--dart-define-from-file=$file',
      ];

  /// Flavor, entry point and dart-define keys, for a picker or a summary.
  /// Values stay out: they can be secrets.
  String get summary {
    final defines = dartDefines.map((define) => define.split('=').first);
    return [
      if (flavor case final flavor?) 'flavor $flavor',
      if (target case final target?) target,
      if (defines.isNotEmpty) 'defines ${defines.join(', ')}',
      if (dartDefineFiles.isNotEmpty)
        'defines from ${dartDefineFiles.join(', ')}',
    ].join(' · ');
  }

  /// This build for [flavor], when it names none.
  BuildProfile withFlavor(String? flavor) => switch (this.flavor) {
        null when flavor != null => BuildProfile(
            name: name,
            flavor: flavor,
            target: target,
            dartDefines: dartDefines,
            dartDefineFiles: dartDefineFiles,
          ),
        _ => this,
      };

  /// Same build, whatever the name.
  bool sameBuild(BuildProfile other) =>
      flavor == other.flavor &&
      target == other.target &&
      _sameList(dartDefines, other.dartDefines) &&
      _sameList(dartDefineFiles, other.dartDefineFiles);

  Map<String, Object?> toJson() => {
        'name': name,
        if (flavor != null) 'flavor': flavor,
        if (target != null) 'target': target,
        if (dartDefines.isNotEmpty) 'dartDefines': dartDefines,
        if (dartDefineFiles.isNotEmpty) 'dartDefineFiles': dartDefineFiles,
      };

  static BuildProfile? fromJson(Object? json) => switch (json) {
        {'name': final String name} && final Map map => BuildProfile(
            name: name,
            flavor: map['flavor'] as String?,
            target: map['target'] as String?,
            dartDefines: [...?(map['dartDefines'] as List?)?.cast<String>()],
            dartDefineFiles: [
              ...?(map['dartDefineFiles'] as List?)?.cast<String>(),
            ],
          ),
        _ => null,
      };

  /// [standard], then each Flutter run configuration of the project at
  /// [projectRoot], from `.sofluffy/lumide/launch.json` and
  /// `.vscode/launch.json` in it or in [workspaceFolder]. Builds that are
  /// the same appear once.
  static List<BuildProfile> read(
    String projectRoot, {
    String? workspaceFolder,
  }) {
    final folders = {
      projectRoot,
      if (workspaceFolder != null) workspaceFolder,
    };
    final profiles = <BuildProfile>[standard];
    for (final folder in folders) {
      for (final (file, parse) in [
        ('.sofluffy/lumide/launch.json', _fromLumide),
        ('.vscode/launch.json', _fromVscode),
      ]) {
        final launch = io.File(p.join(folder, file));
        if (!launch.existsSync()) {
          continue;
        }
        final Object? json;
        try {
          json = jsonDecode(stripJsonComments(launch.readAsStringSync()));
        } on FormatException {
          continue;
        } on io.FileSystemException {
          continue;
        }
        final configurations = switch (json) {
          {'configurations': final List list} => list,
          _ => const [],
        };
        for (final configuration in configurations) {
          final profile = parse(configuration, folder, projectRoot);
          if (profile == null) {
            continue;
          }
          if (profiles.any((known) => known.sameBuild(profile))) {
            continue;
          }
          profiles.add(profile);
        }
      }
    }
    return profiles;
  }

  static BuildProfile? _fromLumide(
    Object? configuration,
    String folder,
    String projectRoot,
  ) {
    if (configuration
        case {
              'name': final String name,
              'provider': 'lumide_flutter.flutter',
            } &&
            final Map entry) {
      final config = switch (entry['config']) {
        final Map config => config,
        _ => const {},
      };
      return _profile(
        name: name,
        flavor: config['flavor'] as String?,
        target: config['target'] as String?,
        toolArgs: [...?(config['toolArgs'] as List?)?.map((arg) => '$arg')],
        folder: folder,
        projectRoot: projectRoot,
      );
    }
    return null;
  }

  static BuildProfile? _fromVscode(
    Object? configuration,
    String folder,
    String projectRoot,
  ) {
    if (configuration
        case {
              'name': final String name,
              'type': 'dart',
              'request': 'launch',
            } &&
            final Map entry) {
      final program = entry['program'] as String?;
      if (program != null && _isTest(program)) {
        return null;
      }
      return _profile(
        name: name,
        flavor: entry['flavorName'] as String?,
        target: program,
        toolArgs: [...?(entry['toolArgs'] as List?)?.map((arg) => '$arg')],
        folder: folder,
        projectRoot: projectRoot,
      );
    }
    return null;
  }

  static BuildProfile? _profile({
    required String name,
    required String? flavor,
    required String? target,
    required List<String> toolArgs,
    required String folder,
    required String projectRoot,
  }) {
    final args = _ToolArgs.parse(toolArgs);
    final resolvedTarget = switch (target ?? args.target) {
      final target? => _relativeTarget(target, folder, projectRoot),
      null => null,
    };
    if (resolvedTarget == _outsideProject) {
      return null;
    }

    return BuildProfile(
      name: name,
      flavor: switch (flavor ?? args.flavor) {
        final flavor? when flavor.trim().isNotEmpty => flavor.trim(),
        _ => null,
      },
      target: switch (resolvedTarget) {
        'lib/main.dart' => null,
        final target => target,
      },
      dartDefines: args.dartDefines,
      dartDefineFiles: [
        for (final file in args.dartDefineFiles)
          _relativeTarget(file, folder, projectRoot) ?? file,
      ],
    );
  }

  static const _outsideProject = '\u0000outside';

  /// [path] relative to [projectRoot], with `${workspaceFolder}` resolved
  /// against [folder]; [_outsideProject] when it is in another project.
  static String? _relativeTarget(
    String path,
    String folder,
    String projectRoot,
  ) {
    final expanded = path
        .replaceAll(r'${workspaceFolder}', folder)
        .replaceAll(r'${workspaceRoot}', folder);
    final absolute = p.normalize(switch (p.isAbsolute(expanded)) {
      true => expanded,
      false => p.join(folder, expanded),
    });
    if (!p.isWithin(projectRoot, absolute)) {
      return _outsideProject;
    }
    return p.posix.joinAll(p.split(p.relative(absolute, from: projectRoot)));
  }

  static bool _isTest(String program) =>
      program.endsWith('_test.dart') ||
      p.split(program).any(
            (part) => part == 'test' || part == 'integration_test',
          );

  static bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var index = 0; index < a.length; index++) a[index] == b[index]]
          .every((same) => same);
}

/// The build flags in a run configuration's Flutter tool arguments.
class _ToolArgs {
  _ToolArgs();

  String? flavor;
  String? target;
  final dartDefines = <String>[];
  final dartDefineFiles = <String>[];

  static _ToolArgs parse(List<String> args) {
    final parsed = _ToolArgs();
    for (var index = 0; index < args.length; index++) {
      final arg = args[index];
      String? next() {
        index++;
        return args.elementAtOrNull(index);
      }

      for (final (names, assign) in <(List<String>, void Function(String))>[
        (['--flavor'], (value) => parsed.flavor = value),
        (['--target', '-t'], (value) => parsed.target = value),
        (['--dart-define', '-D'], parsed.dartDefines.add),
        (['--dart-define-from-file'], parsed.dartDefineFiles.add),
      ]) {
        for (final name in names) {
          if (arg.startsWith('$name=')) {
            assign(arg.substring(name.length + 1));
            continue;
          }
          if (arg != name) {
            continue;
          }
          if (next() case final value?) {
            assign(value);
          }
        }
      }
    }
    return parsed;
  }
}

/// [source] without `//` and `/* */` comments and trailing commas, as VS
/// Code allows in `launch.json`.
String stripJsonComments(String source) {
  final output = StringBuffer();
  var index = 0;
  var inString = false;
  while (index < source.length) {
    final char = source[index];
    final next = switch (index + 1 < source.length) {
      true => source[index + 1],
      false => '',
    };
    if (inString) {
      output.write(char);
      if (char == r'\') {
        output.write(next);
        index += 2;
        continue;
      }
      if (char == '"') {
        inString = false;
      }
      index++;
      continue;
    }
    if (char == '"') {
      inString = true;
      output.write(char);
      index++;
      continue;
    }
    if (char == '/' && next == '/') {
      while (index < source.length && source[index] != '\n') {
        index++;
      }
      continue;
    }
    if (char == '/' && next == '*') {
      final end = source.indexOf('*/', index + 2);
      index = switch (end) {
        -1 => source.length,
        _ => end + 2,
      };
      continue;
    }
    output.write(char);
    index++;
  }
  return output.toString().replaceAllMapped(
      RegExp(r',(\s*[}\]])'), (match) => match.group(1) ?? '');
}
