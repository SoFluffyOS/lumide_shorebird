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

  /// The fingerprint of the files as they are now. Files whose size and
  /// modification time haven't changed since the last read keep their hash.
  Future<Fingerprint> read() async {
    final pubspec = Pubspec.parse(_readFile('pubspec.yaml') ?? '');
    final paths = await _workingTreeFiles(pubspec);
    final stats = await _stat(paths);

    final hashes = <String, String>{};
    final stale = <String>[];
    for (final MapEntry(key: path, value: stat) in stats.entries) {
      final cached = _hashes[path];
      if (cached != null &&
          cached.size == stat.size &&
          cached.modified == stat.modified) {
        hashes[path] = cached.hash;
        continue;
      }
      stale.add(path);
    }
    hashes.addAll(await _hashFiles(stale));

    _hashes
      ..clear()
      ..addAll({
        for (final MapEntry(key: path, value: hash) in hashes.entries)
          if (stats[path] case final stat?)
            path: (size: stat.size, modified: stat.modified, hash: hash),
      });

    final entries = <String, String>{};
    for (final path in paths) {
      final hash = hashes[path];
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

  /// Hashes by path from the last [read], with the size and time they had.
  final _hashes = <String, ({int size, DateTime modified, String hash})>{};

  /// Each existing file's stat; files deleted since they were listed are
  /// left out.
  Future<Map<String, io.FileStat>> _stat(List<String> paths) async {
    final stats = <String, io.FileStat>{};
    for (var start = 0; start < paths.length; start += 64) {
      final batch = paths.skip(start).take(64).toList();
      final results = await Future.wait(
        batch.map((path) => io.FileStat.stat(p.join(projectRoot, path))),
      );
      for (final (index, stat) in results.indexed) {
        if (stat.type == io.FileSystemEntityType.file) {
          stats[batch[index]] = stat;
        }
      }
    }
    return stats;
  }

  /// The fingerprint of the project at git [ref], such as a release tag.
  /// Null when git can't read it.
  Future<Fingerprint?> readAt(String ref) async {
    final git = this.git;
    if (git == null || ref.trim().isEmpty || ref.startsWith('-')) {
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
    final assets = _assetPathspecs(pubspec);
    if (git case final git?) {
      final listed = await git([
        'ls-files',
        '-z',
        '--cached',
        '--others',
        '--exclude-standard',
        '--',
        ...nativeFolders,
        ...assets,
      ]);
      if (listed.exitCode == 0) {
        return _select(
          listed.stdout.split('\u0000').where((path) => path.isNotEmpty),
          pubspec,
        ).toList();
      }
    }

    final found = <String>[];
    for (final folder in nativeFolders) {
      await _walk(folder, found, maxDepth: null);
    }
    for (final asset in assets) {
      // A folder entry bundles its files and their 2.0x/ variants only.
      await _walk(asset, found, maxDepth: 2);
    }
    return _select(found, pubspec).toList();
  }

  /// Adds the files under [relative] to [found], without going into the
  /// folders a build or a tool fills, nor following links.
  Future<void> _walk(
    String relative,
    List<String> found, {
    required int? maxDepth,
  }) async {
    final path = p.join(projectRoot, relative);
    final type = await io.FileSystemEntity.type(path, followLinks: false);
    if (type == io.FileSystemEntityType.file) {
      found.add(p.posix.joinAll(p.split(relative)));
      return;
    }
    if (type != io.FileSystemEntityType.directory) {
      return;
    }

    Future<void> visit(io.Directory directory, int depth) async {
      final List<io.FileSystemEntity> children;
      try {
        children = await directory.list(followLinks: false).toList();
      } on io.FileSystemException {
        return;
      }
      for (final child in children) {
        final name = p.basename(child.path);
        if (child is io.File) {
          found.add(
            p.posix.joinAll(p.split(p.relative(child.path, from: projectRoot))),
          );
          continue;
        }
        if (child is! io.Directory || _ignoredFolders.contains(name)) {
          continue;
        }
        if (maxDepth == null || depth + 1 < maxDepth) {
          await visit(child, depth + 1);
        }
      }
    }

    await visit(io.Directory(path), 0);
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

  /// Each file's git blob id, by path, with git's filters (line endings)
  /// in a repository, else hashed here. Files that can't be read are left
  /// out.
  Future<Map<String, String>> _hashFiles(List<String> paths) async {
    if (paths.isEmpty) {
      return const {};
    }
    final hashable = paths.where((path) => !path.contains('\n')).toList();
    if (git case final git?) {
      final hashed = await git(
        ['hash-object', '--stdin-paths'],
        stdin: '${hashable.join('\n')}\n',
      );
      final hashes = const LineSplitter().convert(hashed.stdout.trim());
      if (hashed.exitCode == 0 && hashes.length == hashable.length) {
        return {
          for (final (index, path) in hashable.indexed) path: hashes[index],
        };
      }
    }

    final hashes = <String, String>{};
    for (final path in hashable) {
      if (await blobIdOf(io.File(p.join(projectRoot, path))) case final hash?) {
        hashes[path] = hash;
      }
    }
    return hashes;
  }

  /// Git's id for a file with [bytes].
  static String blobId(List<int> bytes) {
    final output = _DigestSink();
    sha1.startChunkedConversion(output)
      ..add(utf8.encode('blob ${bytes.length}\u0000'))
      ..add(bytes)
      ..close();
    return output.value.toString();
  }

  /// Git's id for [file], read in chunks so a large asset never sits in
  /// memory whole; null when it can't be read.
  static Future<String?> blobIdOf(io.File file) async {
    try {
      final length = await file.length();
      final output = _DigestSink();
      final input = sha1.startChunkedConversion(output)
        ..add(utf8.encode('blob $length\u0000'));
      await for (final chunk in file.openRead()) {
        input.add(chunk);
      }
      input.close();
      return output.value.toString();
    } on io.FileSystemException {
      return null;
    }
  }

  static Future<String?> _show(GitRun git, String ref, String path) async {
    final shown = await git(['show', '$ref:./$path']);
    if (shown.exitCode != 0) {
      return null;
    }
    return shown.stdout;
  }

  String? _readFile(String path) {
    try {
      final file = io.File(p.join(projectRoot, path));
      if (!file.existsSync()) {
        return null;
      }
      return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    } on io.FileSystemException {
      return null;
    }
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
