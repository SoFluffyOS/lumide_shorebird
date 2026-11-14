import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:lumide_api/lumide_api.dart';
import 'package:lumide_shorebird/src/baselines/baseline.dart';
import 'package:lumide_shorebird/src/baselines/baseline_store.dart';
import 'package:lumide_shorebird/src/constants.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint.dart';
import 'package:lumide_shorebird/src/fingerprint/fingerprint_reader.dart';
import 'package:lumide_shorebird/src/project/build_profile.dart';
import 'package:lumide_shorebird/src/project/shorebird_project.dart';
import 'package:path/path.dart' as p;

/// Whether a project's code can still ship as a patch to its release.
class Patchability {
  const Patchability({this.baseline, this.changes = const []});

  /// The release the code is compared with; null until one is picked.
  final Baseline? baseline;
  final List<FingerprintChange> changes;

  /// Changes a patch can't ship: native files and plugins.
  List<FingerprintChange> get releaseChanges =>
      changes.where((change) => change.kind.needsRelease).toList();

  /// Asset changes, which a patch leaves out.
  List<FingerprintChange> get assetChanges =>
      changes.where((change) => !change.kind.needsRelease).toList();

  bool get needsRelease => releaseChanges.isNotEmpty;
}

/// Compares each project with its release baseline as files change, and
/// puts what a patch can't ship on the changed files.
class PatchabilityService {
  PatchabilityService(
    this._context,
    this._store, {
    this.onChanged,
    this.log,
    Duration debounce = const Duration(milliseconds: 800),
  }) : _debounce = debounce;

  final LumideContext _context;
  final BaselineStore _store;
  final Duration _debounce;

  final void Function(String message)? log;

  /// Called after a project's [Patchability] changed.
  void Function(ShorebirdProject project)? onChanged;

  final _states = <String, Patchability>{};
  final _timers = <String, Timer>{};
  final _published = <String, Map<String, String>>{};
  var _disposed = false;
  final _gits = <String, Future<GitRun?>>{};

  Patchability of(ShorebirdProject project) =>
      _states[project.root] ?? const Patchability();

  /// Git in [project]'s folder, or null outside a repository.
  Future<GitRun?> gitFor(ShorebirdProject project) async {
    final git = await _gits.putIfAbsent(project.root, () async {
      Future<ProcessResult> git(List<String> arguments, {String? stdin}) =>
          _context.shell.run(
            'git',
            arguments,
            workingDirectory: project.root,
            stdin: stdin,
          );

      try {
        final inside = await git(['rev-parse', '--is-inside-work-tree']);
        if (inside.exitCode == 0 && inside.stdout.trim() == 'true') {
          return git;
        }
      } catch (_) {}
      return null;
    });
    if (git == null) {
      // Not a repository yet, or no git: ask again next time.
      _gits.remove(project.root)?.ignore();
    }
    return git;
  }

  /// [project]'s reader, kept so files that didn't change keep their hash.
  Future<FingerprintReader> readerFor(ShorebirdProject project) async {
    if (_readers[project.root] case final reader?) {
      return reader;
    }
    final reader = FingerprintReader(project.root, git: await gitFor(project));
    return _readers[project.root] = reader;
  }

  final _readers = <String, FingerprintReader>{};

  /// Each project's latest refresh, so an older one finishing later can't
  /// replace its result.
  final _generations = <String, int>{};

  /// Compares [project] with its baseline for [appId] again, soon, once
  /// files stop changing.
  void schedule(ShorebirdProject project, {required String? appId}) {
    if (_disposed) {
      return;
    }
    _timers[project.root]?.cancel();
    _timers[project.root] = Timer(
      _debounce,
      () => unawaited(refresh(project, appId: appId)),
    );
  }

  /// Compares [project] with its baseline for [appId] now.
  Future<Patchability> refresh(
    ShorebirdProject project, {
    required String? appId,
  }) async {
    _timers.remove(project.root)?.cancel();
    final generation = (_generations[project.root] ?? 0) + 1;
    _generations[project.root] = generation;

    final baseline = switch (appId) {
      final appId? => _store.active(project.root, appId),
      null => null,
    };
    if (baseline == null) {
      return _publish(project, const Patchability());
    }

    final reader = await readerFor(project);
    final Fingerprint current;
    try {
      current = await reader.read();
    } catch (error) {
      log?.call('Could not read ${project.root}: $error');
      return of(project);
    }
    if (_disposed || _generations[project.root] != generation) {
      return of(project);
    }
    return _publish(
      project,
      Patchability(
        baseline: baseline,
        changes: current.changesSince(baseline.fingerprint),
      ),
    );
  }

  /// Compares [project] with release [version] as built from git [ref]
  /// from now on. Null when git can't read [ref].
  Future<Baseline?> baselineFromRef(
    ShorebirdProject project, {
    required String appId,
    required String version,
    required String ref,
  }) async {
    if (ref.trim().isEmpty || ref.startsWith('-')) {
      return null;
    }
    final reader = await readerFor(project);
    final atRef = await reader.readAt(ref);
    if (atRef == null) {
      return null;
    }
    // A commit doesn't keep .flutter-plugins-dependencies: the plugins with
    // native code now stand in for the release's, so removing one later
    // still counts.
    final fingerprint = Fingerprint(
      atRef.entries,
      nativePlugins: (await reader.read()).nativePlugins,
    );

    final baseline = Baseline(
      appId: appId,
      version: version,
      source: BaselineSource.gitRef,
      fingerprint: fingerprint,
      createdAt: DateTime.now(),
      ref: ref,
      commit: await _commit(project, ref),
    );
    await _store.save(project.root, baseline);
    await refresh(project, appId: appId);
    return baseline;
  }

  /// Compares [project] with release [version] as its files are now: right
  /// after Lumide released it, or when the user says the code is what
  /// shipped.
  Future<Baseline> baselineFromFiles(
    ShorebirdProject project, {
    required String appId,
    required String version,
    required BaselineSource source,
    BuildProfile? profile,
    String? flutterVersion,
  }) async {
    final reader = await readerFor(project);
    final baseline = Baseline(
      appId: appId,
      version: version,
      source: source,
      fingerprint: await reader.read(),
      createdAt: DateTime.now(),
      commit: await _commit(project, 'HEAD'),
      profile: profile,
      flutterVersion: flutterVersion,
    );
    await _store.save(project.root, baseline);
    await refresh(project, appId: appId);
    return baseline;
  }

  /// After Shorebird patched release [version] for [platforms] without
  /// leaving anything out, takes those platforms' native files and the
  /// assets as they are now as the release's: Shorebird compared the builds,
  /// so their differences don't change them. Plugin versions are taken only
  /// when every platform of the release was patched ([everyPlatform]).
  /// Does nothing without a baseline for [version].
  Future<void> adoptFiles(
    ShorebirdProject project, {
    required String appId,
    required String version,
    required List<String> platforms,
    required bool everyPlatform,
  }) async {
    final baseline = _store.find(project.root, appId, version);
    if (baseline == null) {
      return;
    }
    final reader = await readerFor(project);
    final current = await reader.read();
    final adopted = adoptedEntries(
      baseline.fingerprint,
      current,
      platforms: platforms,
      everyPlatform: everyPlatform,
    );
    await _store.save(
      project.root,
      Baseline(
        appId: appId,
        version: version,
        source: baseline.source,
        fingerprint: adopted,
        createdAt: baseline.createdAt,
        ref: baseline.ref,
        commit: baseline.commit,
        profile: baseline.profile,
        flutterVersion: baseline.flutterVersion,
      ),
    );
    await refresh(project, appId: appId);
  }

  /// [baseline] with [current]'s entries for the native folders of
  /// [platforms], the assets, and when [everyPlatform], the packages.
  static Fingerprint adoptedEntries(
    Fingerprint baseline,
    Fingerprint current, {
    required List<String> platforms,
    required bool everyPlatform,
  }) {
    final folders = {
      for (final platform in platforms)
        switch (platform) {
          'aar' => 'android',
          'ios-framework' => 'ios',
          final other => other,
        },
    };
    bool adopts(String key) {
      if (key.startsWith(Fingerprint.assetPrefix)) {
        return true;
      }
      if (key.startsWith(Fingerprint.packagePrefix)) {
        return everyPlatform;
      }
      if (key.startsWith(Fingerprint.nativePrefix)) {
        final path = key.substring(Fingerprint.nativePrefix.length);
        return folders.contains(path.split('/').first);
      }
      return false;
    }

    return Fingerprint(
      {
        for (final MapEntry(:key, :value) in baseline.entries.entries)
          if (!adopts(key)) key: value,
        for (final MapEntry(:key, :value) in current.entries.entries)
          if (adopts(key)) key: value,
      },
      nativePlugins: {
        ...?baseline.nativePlugins,
        ...?current.nativePlugins,
      },
    );
  }

  Future<String?> _commit(ShorebirdProject project, String ref) async {
    final git = await gitFor(project);
    if (git == null) {
      return null;
    }
    final parsed = await git(['rev-parse', '--verify', '$ref^{commit}']);
    if (parsed.exitCode != 0) {
      return null;
    }
    return parsed.stdout.trim();
  }

  /// Keeps [patchability] and sends Lumide only the files whose
  /// diagnostics changed.
  Future<Patchability> _publish(
    ShorebirdProject project,
    Patchability patchability,
  ) async {
    if (_disposed) {
      return patchability;
    }
    _states[project.root] = patchability;

    final diagnostics = {
      for (final MapEntry(key: uri, value: list)
          in diagnosticsFor(project, patchability).entries)
        uri: (list, list.map(_describe).join('\n')),
    };
    final previous = _published[project.root] ?? const {};
    _published[project.root] = {
      for (final MapEntry(key: uri, value: (_, text)) in diagnostics.entries)
        uri: text,
    };
    try {
      for (final uri in previous.keys) {
        if (!diagnostics.containsKey(uri)) {
          await _context.languages.clearDiagnostics(collectionPatch, uri: uri);
        }
      }
      for (final MapEntry(key: uri, value: (list, text))
          in diagnostics.entries) {
        if (previous[uri] != text) {
          await _context.languages.setDiagnostics(collectionPatch, uri, list);
        }
      }
    } catch (error) {
      log?.call('Could not publish diagnostics: $error');
    }

    onChanged?.call(project);
    return patchability;
  }

  static String _describe(LumideDiagnostic diagnostic) =>
      '${diagnostic.startLine}:${diagnostic.severity.name}:'
      '${diagnostic.message}';

  /// Forgets [root], once it is no longer a project, and clears what it
  /// showed.
  Future<void> forget(String root) async {
    _timers.remove(root)?.cancel();
    _states.remove(root);
    _readers.remove(root);
    _gits.remove(root)?.ignore();
    _generations.remove(root);
    for (final uri in (_published.remove(root) ?? const {}).keys) {
      await _context.languages.clearDiagnostics(collectionPatch, uri: uri);
    }
  }

  /// A warning on each file and plugin a patch can't ship, by file URI.
  static Map<String, List<LumideDiagnostic>> diagnosticsFor(
    ShorebirdProject project,
    Patchability patchability,
  ) {
    final baseline = patchability.baseline;
    if (baseline == null) {
      return const {};
    }

    final release = 'release ${baseline.version}';
    List<String>? lockLines;
    List<String> readLock() => lockLines ??= _lockLines(project);
    final diagnostics = <String, List<LumideDiagnostic>>{};
    void add(String path, int line, String message,
        LumideDiagnosticSeverity severity) {
      diagnostics.putIfAbsent(Uri.file(path).toString(), () => []).add(
            LumideDiagnostic(
              message: message,
              startLine: line,
              severity: severity,
              source: 'shorebird',
            ),
          );
    }

    for (final change in patchability.changes) {
      final happened = switch (change.type) {
        ChangeType.added => 'Added',
        ChangeType.changed => 'Changed',
        ChangeType.removed => 'Removed',
      };
      switch (change.kind) {
        case ChangeKind.native when change.type != ChangeType.removed:
          add(
            p.join(project.root, change.name),
            0,
            "$happened since $release. A patch can't ship native code: "
            'release a new version for this change.',
            LumideDiagnosticSeverity.warning,
          );
        case ChangeKind.asset when change.type != ChangeType.removed:
          add(
            p.join(project.root, change.name),
            0,
            '$happened since $release. A patch leaves asset changes out: '
            'the app keeps the released file until the next release.',
            LumideDiagnosticSeverity.information,
          );
        case ChangeKind.plugin:
          final what = switch (change.type) {
            ChangeType.added => 'was added',
            ChangeType.removed => 'was removed',
            ChangeType.changed => 'changed (${change.versionChange})',
          };
          final declared = declaringPackage(project, change.name);
          final which = switch (declared) {
            final declared? when declared != change.name =>
              '${change.name} (from $declared)',
            _ => change.name,
          };
          final message = '$which has native code and $what since '
              "$release. A patch can't ship it: release a new version.";
          final (path, line) =
              _packageLine(project, declared ?? change.name, readLock);
          add(path, line, message, LumideDiagnosticSeverity.warning);
        case ChangeKind.native || ChangeKind.asset:
          break;
      }
    }
    return diagnostics;
  }

  /// The dependency in `pubspec.yaml` that brings [package] in: itself, or
  /// for a platform package such as `url_launcher_android`, the plugin it
  /// implements, `url_launcher`. Null when neither is declared.
  static String? declaringPackage(ShorebirdProject project, String package) {
    final declared = project.pubspec.dependencyLines;
    var name = package;
    while (true) {
      if (declared.containsKey(name)) {
        return name;
      }
      final cut = name.lastIndexOf('_');
      if (cut <= 0) {
        return null;
      }
      name = name.substring(0, cut);
    }
  }

  /// Where [package] is declared: its line in `pubspec.yaml`, else in
  /// `pubspec.lock`.
  static (String, int) _packageLine(
    ShorebirdProject project,
    String package,
    List<String> Function() lockLines,
  ) {
    if (project.pubspec.dependencyLines[package] case final line?) {
      return (project.pubspecPath, line);
    }

    final index = lockLines().indexOf('  $package:');
    if (index >= 0) {
      return (project.lockPath, index);
    }
    return (project.pubspecPath, 0);
  }

  static List<String> _lockLines(ShorebirdProject project) {
    try {
      final lock = io.File(project.lockPath);
      if (!lock.existsSync()) {
        return const [];
      }
      return const LineSplitter().convert(
        utf8.decode(lock.readAsBytesSync(), allowMalformed: true),
      );
    } on io.FileSystemException {
      return const [];
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    await _context.languages.clearDiagnostics(collectionPatch);
  }
}
