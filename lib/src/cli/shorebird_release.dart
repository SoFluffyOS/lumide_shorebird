/// A release, as `shorebird releases list --json` prints it.
class ShorebirdRelease {
  const ShorebirdRelease({
    required this.id,
    required this.appId,
    required this.version,
    required this.platforms,
    this.flutterVersion,
    this.flutterRevision,
    this.createdAt,
    this.activePlatforms = const {},
  });

  final int id;
  final String appId;
  final String version;

  /// `android`, `ios`, `macos`, … the release has a build for.
  final List<String> platforms;

  /// The platforms whose upload finished.
  final Set<String> activePlatforms;
  final String? flutterVersion;
  final String? flutterRevision;
  final DateTime? createdAt;

  static ShorebirdRelease? fromJson(Object? json) {
    if (json
        case {
              'id': final int id,
              'app_id': final String appId,
              'version': final String version,
            } &&
            final Map map) {
      final statuses = switch (map['platform_statuses']) {
        final Map statuses => statuses,
        _ => const {},
      };
      return ShorebirdRelease(
        id: id,
        appId: appId,
        version: version,
        platforms: switch (map['platforms']) {
          final Map platforms => [for (final key in platforms.keys) '$key'],
          _ => [for (final key in statuses.keys) '$key'],
        },
        activePlatforms: {
          for (final MapEntry(:key, :value) in statuses.entries)
            if (value == 'active') '$key',
        },
        flutterVersion: map['flutter_version'] as String?,
        flutterRevision: map['flutter_revision'] as String?,
        createdAt: switch (map['created_at']) {
          final String at => DateTime.tryParse(at),
          _ => null,
        },
      );
    }
    return null;
  }

  /// The releases in a `releases list` answer, newest first.
  static List<ShorebirdRelease> listFrom(Map<String, dynamic> data) {
    final releases = switch (data['releases']) {
      final List list => list.map(fromJson).nonNulls.toList(),
      _ => <ShorebirdRelease>[],
    };
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    releases.sort(
      (a, b) => (b.createdAt ?? epoch).compareTo(a.createdAt ?? epoch),
    );
    return releases;
  }

  /// "Android, iOS".
  String get platformLabel => platforms.map(platformName).join(', ');
}

/// A platform's display name.
String platformName(String platform) => switch (platform) {
      'android' => 'Android',
      'ios' => 'iOS',
      'macos' => 'macOS',
      'linux' => 'Linux',
      'windows' => 'Windows',
      'aar' => 'Android Archive',
      'ios-framework' => 'iOS Framework',
      final other => other,
    };
