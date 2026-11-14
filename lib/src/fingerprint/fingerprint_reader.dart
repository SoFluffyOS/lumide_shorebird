import 'dart:convert';
import 'dart:io' as io;

import 'package:crypto/crypto.dart';
import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint.dart';
import 'package:lumide_shorebird/src/project/pubspec.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Runs git in the project's folder.
typedef GitRun = Future<ProcessResult> Function(
  List<String> arguments, {
  String? stdin,
});

/// Reads a project's [Fingerprint] from its files or from a git commit.
class FingerprintReader {
  FingerprintReader(this.projectRoot, {this.git});

  final String projectRoot;

  /// Git in [projectRoot]; null outside a repository.
  final GitRun? git;

  static const nativeFolders = ['android', 'ios', 'macos', 'linux', 'windows'];

  /// Folders a build makes or tools fill, never part of a release's source.
  static const _ignoredFolders = {
    'build',
    '.gradle',
    '.cxx',
    '.externalNativeBuild',
    '.idea',
    '.kotlin',
    'captures',
    'Pods',
    '.symlinks',
    'ephemeral',
    'xcuserdata',
    'DerivedData',
    '.dart_tool',
  };

  /// Files Flutter generates for the machine it runs on.
  static const _ignoredFiles = {
    'local.properties',
    '.DS_Store',
    'Generated.xcconfig',
    'flutter_export_environment.sh',
    'flutter_lldb_helper.py',
    'flutter_lldbinit',
    'generated_plugins.cmake',
  };

  /// Whether [path], relative to the project, is part of the fingerprint
  /// as a native file.
  static bool isNativePath(String path) {
    final parts = p.posix.split(path);
    if (parts.length < 2 || !nativeFolders.contains(parts.first)) {
      return false;
    }
    if (parts.any(_ignoredFolders.contains)) {
      return false;
    }

    final name = parts.last;
    return !_ignoredFiles.contains(name) &&
        !name.startsWith('GeneratedPluginRegistrant.') &&
        !name.startsWith('generated_plugin_registrant.') &&
        !name.endsWith('.iml');
  }

  /// Whether [path] is bundled by an [assets] or [fonts] entry. A folder
  /// entry takes its files and their resolution variants (`2.0x/`).
  static bool isAssetPath(
    String path,
    List<String> assets,
    List<String> fonts,
  ) {
    if (path == 'shorebird.yaml') {
      return false;
    }
    if (fonts.contains(path)) {
      return true;
    }

    for (final asset in assets) {
      if (!asset.endsWith('/')) {
        if (path == asset) {
          return true;
        }
        continue;
      }
      if (!path.startsWith(asset)) {
        continue;
      }
      final rest = p.posix.split(path.substring(asset.length));
      if (rest.length == 1) {
        return true;
      }
      if (rest.length == 2 && RegExp(r'^\d+(\.\d+)?x$').hasMatch(rest.first)) {
        return true;
      }
    }
    return false;
  }

  /// The fingerprint of the files as they are now.
  Future<Fingerprint> read() async {
    final pubspec = Pubspec.parse(_readFile('pubspec.yaml') ?? '');
    final paths = await _workingTreeFiles(pubspec);
    final hashes = await _hashFiles(paths);

    final entries = <String, String>{};
    for (final (index, path) in paths.indexed) {
      final hash = hashes.elementAtOrNull(index);
      if (hash == null) {
        continue;
      }
      final prefix = switch (isNativePath(path)) {
        true => Fingerprint.nativePrefix,
        false => Fingerprint.assetPrefix,
      };
      entries['$prefix$path'] = hash;
    }
    entries.addAll(packageEntries(_readFile('pubspec.lock')));

    return Fingerprint(entries, nativePlugins: _nativePlugins());
  }

  /// The fingerprint of the project at git [ref], such as a release tag.
  /// Null when git can't read it.
  Future<Fingerprint?> readAt(String ref) async {
    final git = this.git;
    if (git == null) {
      return null;
    }

    final pubspecSource = await _show(git, ref, 'pubspec.yaml');
    if (pubspecSource == null) {
      return null;
    }
    final pubspec = Pubspec.parse(pubspecSource);

    final listing = await git([
      'ls-tree',
      '-r',
      '-z',
      ref,
      '--',
      ...nativeFolders,
      ..._assetPathspecs(pubspec),
    ]);
    if (listing.exitCode != 0) {
      return null;
    }

    final entries = <String, String>{};
    for (final record in listing.stdout.split('\u0000')) {
      final tab = record.indexOf('\t');
      if (tab < 0) {
        continue;
      }
      final path = record.substring(tab + 1);
      if (record.substring(0, tab).split(' ')
          case [_, 'blob', final hash, ...]) {
        if (isNativePath(path)) {
          entries['${Fingerprint.nativePrefix}$path'] = hash;
          continue;
        }
        if (isAssetPath(path, pubspec.assets, pubspec.fonts)) {
          entries['${Fingerprint.assetPrefix}$path'] = hash;
        }
      }
    }
    entries.addAll(packageEntries(await _show(git, ref, 'pubspec.lock')));

    return Fingerprint(entries);
  }

  /// `package:<name>` entries for every package in [lock], a
  /// `pubspec.lock`, except the SDK's own.
  static Map<String, String> packageEntries(String? lock) {
    if (lock == null) {
      return const {};
    }

    final Object? yaml;
    try {
      yaml = loadYaml(lock);
    } on YamlException {
      return const {};
    }
    final packages = switch (yaml) {
      {'packages': final Map packages} => packages,
      _ => const {},
    };

    final entries = <String, String>{};
    for (final MapEntry(:key, :value) in packages.entries) {
      if (value is! Map || value['source'] == 'sdk') {
        continue;
      }
      final description = value['description'];
      final pinned = switch ((value['source'], description)) {
        ('git', {'resolved-ref': final ref}) => ' $ref',
        ('path', {'path': final path}) => ' $path',
        _ => '',
      };
      entries['${Fingerprint.packagePrefix}$key'] =
          '${value['version']} (${value['source']})$pinned';
    }
    return entries;
  }

  /// The plugins with native code for the platforms the app has a folder
  /// for, from `.flutter-plugins-dependencies`; null before
  /// `flutter pub get` wrote it.
  Set<String>? _nativePlugins() {
    final source = _readFile('.flutter-plugins-dependencies');
    if (source == null) {
      return null;
    }

    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return null;
    }
    final platforms = switch (json) {
      {'plugins': final Map platforms} => platforms,
      _ => const {},
    };
    return {
      for (final MapEntry(key: platform, value: plugins) in platforms.entries)
        if (plugins is List &&
            io.Directory(p.join(projectRoot, '$platform')).existsSync())
          for (final plugin in plugins)
            if (plugin case {'name': final String name}
                when plugin['native_build'] != false)
              name,
    };
  }

  Future<List<String>> _workingTreeFiles(Pubspec pubspec) async {
    if (git case final git?) {
      final listed = await git([
        'ls-files',
        '-z',
        '--cached',
        '--others',
        '--exclude-standard',
        '--',
        ...nativeFolders,
        ..._assetPathspecs(pubspec),
      ]);
      if (listed.exitCode == 0) {
        return _select(
          listed.stdout.split('\u0000').where((path) => path.isNotEmpty),
          pubspec,
        )
            .where((path) => io.File(p.join(projectRoot, path)).existsSync())
            .toList();
      }
    }

    final found = <String>[];
    for (final folder in [...nativeFolders, ..._assetPathspecs(pubspec)]) {
      final entity = p.join(projectRoot, folder);
      if (io.File(entity).existsSync()) {
        found.add(folder);
        continue;
      }
      final directory = io.Directory(entity);
      if (!directory.existsSync()) {
        continue;
      }
      for (final file in directory.listSync(recursive: true)) {
        if (file is io.File) {
          found.add(
            p.posix.joinAll(p.split(p.relative(file.path, from: projectRoot))),
          );
        }
      }
    }
    return _select(found, pubspec).toList();
  }

  Iterable<String> _select(Iterable<String> paths, Pubspec pubspec) =>
      {...paths}
          .where(
            (path) =>
                isNativePath(path) ||
                isAssetPath(path, pubspec.assets, pubspec.fonts),
          )
          .toList()
        ..sort();

  /// Folders and files to list for [pubspec]'s assets.
  static List<String> _assetPathspecs(Pubspec pubspec) => [
        for (final asset in [...pubspec.assets, ...pubspec.fonts])
          if (!asset.startsWith('packages/') && asset != 'shorebird.yaml')
            switch (asset.endsWith('/')) {
              true => asset.substring(0, asset.length - 1),
              false => asset,
            },
      ];

  /// Each file's git blob id, with git's filters (line endings) when in a
  /// repository, else hashed here.
  Future<List<String>> _hashFiles(List<String> paths) async {
    if (paths.isEmpty) {
      return const [];
    }
    if (git case final git?) {
      final hashed = await git(
        ['hash-object', '--stdin-paths'],
        stdin: '${paths.join('\n')}\n',
      );
      final hashes = const LineSplitter().convert(hashed.stdout.trim());
      if (hashed.exitCode == 0 && hashes.length == paths.length) {
        return hashes;
      }
    }
    return [
      for (final path in paths)
        blobId(io.File(p.join(projectRoot, path)).readAsBytesSync()),
    ];
  }

  /// Git's id for a file with [bytes].
  static String blobId(List<int> bytes) => sha1.convert(
      [...utf8.encode('blob ${bytes.length}\u0000'), ...bytes]).toString();

  static Future<String?> _show(GitRun git, String ref, String path) async {
    final shown = await git(['show', '$ref:./$path']);
    if (shown.exitCode != 0) {
      return null;
    }
    return shown.stdout;
  }

  String? _readFile(String path) {
    final file = io.File(p.join(projectRoot, path));
    if (!file.existsSync()) {
      return null;
    }
    return file.readAsStringSync();
  }
}
