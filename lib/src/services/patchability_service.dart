import 'dart:async';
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
    Duration debounce = const Duration(milliseconds: 800),
  }) : _debounce = debounce;

  final LumideContext _context;
  final BaselineStore _store;
  final Duration _debounce;

  /// Called after a project's [Patchability] changed.
  void Function(ShorebirdProject project)? onChanged;

  final _states = <String, Patchability>{};
  final _timers = <String, Timer>{};
  final _published = <String, Set<String>>{};
  final _gits = <String, Future<GitRun?>>{};

  Patchability of(ShorebirdProject project) =>
      _states[project.root] ?? const Patchability();

  /// Git in [project]'s folder, or null outside a repository.
  Future<GitRun?> gitFor(ShorebirdProject project) =>
      _gits.putIfAbsent(project.root, () async {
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

  Future<FingerprintReader> readerFor(ShorebirdProject project) async =>
      FingerprintReader(project.root, git: await gitFor(project));

  /// Compares [project] with its baseline for [appId] again, soon, once
  /// files stop changing.
  void schedule(ShorebirdProject project, {required String? appId}) {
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
    final baseline = switch (appId) {
      final appId? => _store.active(project.root, appId),
      null => null,
    };
    if (baseline == null) {
      return _publish(project, const Patchability());
    }

    final reader = await readerFor(project);
    final current = await reader.read();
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
    final reader = await readerFor(project);
    final fingerprint = await reader.readAt(ref);
    if (fingerprint == null) {
      return null;
    }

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

  Future<Patchability> _publish(
    ShorebirdProject project,
    Patchability patchability,
  ) async {
    _states[project.root] = patchability;

    final diagnostics = diagnosticsFor(project, patchability);
    final previous = _published[project.root] ?? const {};
    for (final uri in previous.difference(diagnostics.keys.toSet())) {
      await _context.languages.clearDiagnostics(collectionPatch, uri: uri);
    }
    for (final MapEntry(key: uri, value: list) in diagnostics.entries) {
      await _context.languages.setDiagnostics(collectionPatch, uri, list);
    }
    _published[project.root] = diagnostics.keys.toSet();

    onChanged?.call(project);
    return patchability;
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
          final message = '${change.name} has native code and $what since '
              "$release. A patch can't ship it: release a new version.";
          final (path, line) = _packageLine(project, change.name);
          add(path, line, message, LumideDiagnosticSeverity.warning);
        case ChangeKind.native || ChangeKind.asset:
          break;
      }
    }
    return diagnostics;
  }

  /// Where [package] is declared: its line in `pubspec.yaml`, else in
  /// `pubspec.lock`.
  static (String, int) _packageLine(ShorebirdProject project, String package) {
    if (project.pubspec.dependencyLines[package] case final line?) {
      return (project.pubspecPath, line);
    }

    final lock = io.File(project.lockPath);
    if (lock.existsSync()) {
      final index = lock.readAsLinesSync().indexOf('  $package:');
      if (index >= 0) {
        return (project.lockPath, index);
      }
    }
    return (project.pubspecPath, 0);
  }

  Future<void> dispose() async {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    await _context.languages.clearDiagnostics(collectionPatch);
  }
}
