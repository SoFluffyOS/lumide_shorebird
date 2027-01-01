import 'dart:convert';
import 'dart:io' as io;

import 'package:lumide_shorebird/src/baselines/baseline.dart';
import 'package:lumide_shorebird/src/cli/shorebird_release.dart';

/// Each project's release baselines and chosen flavor, kept in the plugin's
/// storage so they outlive the session.
class BaselineStore {
  BaselineStore(this.path) {
    _load();
  }

  /// The JSON file.
  final String path;

  var _projects = <String, Map<String, dynamic>>{};

  /// The baseline the code of [projectRoot] is compared with for [appId].
  Baseline? active(String projectRoot, String appId) {
    final project = _projects[projectRoot];
    final version = switch (project?['active']) {
      final Map active => active[appId] as String?,
      _ => null,
    };
    if (version == null) {
      return null;
    }
    return find(projectRoot, appId, version);
  }

  Baseline? find(String projectRoot, String appId, String version) =>
      Baseline.fromJson(
        switch (_projects[projectRoot]?['baselines']) {
          final Map baselines => baselines['$appId@$version'],
          _ => null,
        },
      );

  /// Keeps [baseline], and compares the code with it from now on.
  Future<void> save(String projectRoot, Baseline baseline) async {
    final project = _projects.putIfAbsent(projectRoot, () => {});
    final baselines = switch (project['baselines']) {
      final Map<String, dynamic> baselines => baselines,
      _ => project['baselines'] = <String, dynamic>{},
    };
    baselines['${baseline.appId}@${baseline.version}'] = baseline.toJson();
    final active = switch (project['active']) {
      final Map<String, dynamic> active => active,
      _ => project['active'] = <String, dynamic>{},
    };
    active[baseline.appId] = baseline.version;
    await _write();
  }

  /// Release [version] of [appId] as Shorebird last listed it, so what it
  /// says about the release is known offline too.
  ShorebirdRelease? release(String projectRoot, String appId, String version) =>
      ShorebirdRelease.fromJson(
        switch (_projects[projectRoot]?['releases']) {
          final Map releases => releases['$appId@$version'],
          _ => null,
        },
      );

  /// Keeps [releases] as Shorebird listed them. Whether any was new or
  /// changed.
  Future<bool> keepReleases(
    String projectRoot,
    List<ShorebirdRelease> releases,
  ) async {
    final project = _projects.putIfAbsent(projectRoot, () => {});
    final kept = switch (project['releases']) {
      final Map<String, dynamic> kept => kept,
      _ => project['releases'] = <String, dynamic>{},
    };
    var changed = false;
    for (final release in releases) {
      final key = '${release.appId}@${release.version}';
      final json = release.toJson();
      if (jsonEncode(kept[key]) != jsonEncode(json)) {
        kept[key] = json;
        changed = true;
      }
    }
    if (changed) {
      await _write();
    }
    return changed;
  }

  /// The flavor picked for [projectRoot], if any.
  String? flavor(String projectRoot) =>
      _projects[projectRoot]?['flavor'] as String?;

  Future<void> setFlavor(String projectRoot, String? flavor) async {
    final project = _projects.putIfAbsent(projectRoot, () => {});
    project.remove('flavor');
    if (flavor != null) {
      project['flavor'] = flavor;
    }
    await _write();
  }

  /// The last patch published to a track other than stable, until it is
  /// promoted, moved or rolled back: the one to offer promoting.
  ({String release, int number, String track})? stagedPatch(
    String projectRoot,
  ) =>
      switch (_projects[projectRoot]?['stagedPatch']) {
        {
          'release': final String release,
          'number': final int number,
          'track': final String track,
        } =>
          (release: release, number: number, track: track),
        _ => null,
      };

  Future<void> setStagedPatch(
    String projectRoot,
    ({String release, int number, String track})? patch,
  ) async {
    final project = _projects.putIfAbsent(projectRoot, () => {});
    project.remove('stagedPatch');
    if (patch != null) {
      project['stagedPatch'] = {
        'release': patch.release,
        'number': patch.number,
        'track': patch.track,
      };
    }
    await _write();
  }

  /// Whether [flag] is set for [projectRoot], such as a tip already shown.
  bool flag(String projectRoot, String flag) =>
      switch (_projects[projectRoot]?['flags']) {
        final List flags => flags.contains(flag),
        _ => false,
      };

  Future<void> setFlag(String projectRoot, String flag) async {
    final project = _projects.putIfAbsent(projectRoot, () => {});
    final flags = switch (project['flags']) {
      final List flags => flags,
      _ => project['flags'] = <dynamic>[],
    };
    if (flags.contains(flag)) {
      return;
    }
    flags.add(flag);
    await _write();
  }

  void _load() {
    final file = io.File(path);
    if (!file.existsSync()) {
      return;
    }
    try {
      if (jsonDecode(file.readAsStringSync())
          case {'projects': final Map<String, dynamic> projects}) {
        _projects = {
          for (final MapEntry(:key, :value) in projects.entries)
            if (value case final Map<String, dynamic> project) key: project,
        };
      }
    } on FormatException {
      _projects = {};
    }
  }

  Future<void>? _writing;
  var _writeAgain = false;

  /// Writes the store, one write at a time, through a temporary file, so a
  /// crash mid-write never leaves half a file.
  Future<void> _write() async {
    if (_writing case final writing?) {
      _writeAgain = true;
      return writing;
    }
    final write = _writeNow();
    _writing = write;
    try {
      await write;
    } finally {
      _writing = null;
    }
    if (_writeAgain) {
      _writeAgain = false;
      await _write();
    }
  }

  Future<void> _writeNow() async {
    try {
      final file = io.File(path);
      await file.parent.create(recursive: true);
      final temporary = io.File('$path.tmp');
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert({'projects': _projects}),
        flush: true,
      );
      await temporary.rename(path);
    } on io.FileSystemException {
      // Kept in memory; the next change writes again.
    }
  }
}
