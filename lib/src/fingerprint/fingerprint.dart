/// What a patch can't change: native files, the versions of plugins with
/// native code, and assets, each with its git blob id or version.
class Fingerprint {
  const Fingerprint(this.entries, {this.nativePlugins});

  /// `native:<path>`, `asset:<path>` and `package:<name>`, with the file's
  /// git blob id or the package's resolved version.
  final Map<String, String> entries;

  /// The packages with native code, when known: from
  /// `.flutter-plugins-dependencies`, which only the working tree has.
  final Set<String>? nativePlugins;

  static const nativePrefix = 'native:';
  static const assetPrefix = 'asset:';
  static const packagePrefix = 'package:';

  /// What changed from [baseline] to this one that a patch can't carry.
  /// Packages without native code are left out: a patch updates Dart code.
  List<FingerprintChange> changesSince(Fingerprint baseline) {
    final changes = <FingerprintChange>[];
    final keys = {...baseline.entries.keys, ...entries.keys}.toList()..sort();
    for (final key in keys) {
      final before = baseline.entries[key];
      final after = entries[key];
      if (before == after) {
        continue;
      }

      final type = switch ((before, after)) {
        (null, _) => ChangeType.added,
        (_, null) => ChangeType.removed,
        _ => ChangeType.changed,
      };
      final (kind, name) = _split(key);
      if (kind == null) {
        continue;
      }
      if (kind == ChangeKind.plugin && !_hasNativeCode(name, baseline)) {
        continue;
      }
      changes.add(
        FingerprintChange(
          kind: kind,
          type: type,
          name: name,
          before: before,
          after: after,
        ),
      );
    }
    return changes
      ..sort(
        (a, b) => switch (a.kind.index.compareTo(b.kind.index)) {
          0 => a.name.compareTo(b.name),
          final order => order,
        },
      );
  }

  bool _hasNativeCode(String package, Fingerprint baseline) {
    final known = [nativePlugins, baseline.nativePlugins].nonNulls;
    if (known.isEmpty) {
      return true;
    }
    return known.any((plugins) => plugins.contains(package));
  }

  static (ChangeKind?, String) _split(String key) {
    for (final (prefix, kind) in [
      (nativePrefix, ChangeKind.native),
      (assetPrefix, ChangeKind.asset),
      (packagePrefix, ChangeKind.plugin),
    ]) {
      if (key.startsWith(prefix)) {
        return (kind, key.substring(prefix.length));
      }
    }
    return (null, key);
  }

  Map<String, Object?> toJson() => {
        'entries': entries,
        if (nativePlugins case final plugins?)
          'nativePlugins': plugins.toList()..sort(),
      };

  static Fingerprint? fromJson(Object? json) => switch (json) {
        {'entries': final Map entries} && final Map map => Fingerprint(
            entries.map((key, value) => MapEntry('$key', '$value')),
            nativePlugins: switch (map['nativePlugins']) {
              final List plugins => {for (final plugin in plugins) '$plugin'},
              _ => null,
            },
          ),
        _ => null,
      };
}

enum ChangeKind {
  /// A file under android/, ios/, macos/, linux/ or windows/.
  native,

  /// A package with native code: added, removed or at another version.
  plugin,

  /// A file under pubspec's assets or fonts.
  asset;

  /// Whether a patch can't ship it, so it needs a new release. An asset
  /// ships with the patch or stays out of it, but never stops it.
  bool get needsRelease => this != asset;
}

enum ChangeType { added, changed, removed }

class FingerprintChange {
  const FingerprintChange({
    required this.kind,
    required this.type,
    required this.name,
    this.before,
    this.after,
  });

  final ChangeKind kind;
  final ChangeType type;

  /// The path relative to the project, or the package name.
  final String name;
  final String? before;
  final String? after;

  /// "ios/Podfile (changed)", "camera 0.10.5 → 0.11.0".
  String get label => switch ((kind, type)) {
        (ChangeKind.plugin, ChangeType.changed) => '$name $versionChange',
        (ChangeKind.plugin, ChangeType.added) => '$name (added)',
        (ChangeKind.plugin, ChangeType.removed) => '$name (removed)',
        (_, final type) => '$name (${type.name})',
      };

  /// "0.10.5 → 0.11.0", for a package.
  String get versionChange => '${_version(before)} → ${_version(after)}';

  static String _version(String? value) => (value ?? '').split(' ').first;
}
