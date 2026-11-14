import 'package:lumide_shorebird/src/fingerprint/fingerprint.dart';
import 'package:lumide_shorebird/src/project/build_profile.dart';

/// Where a release's [Baseline] came from.
enum BaselineSource {
  /// Lumide made the release and kept its fingerprint.
  lumideRelease,

  /// A git tag or commit the release was built from.
  gitRef,

  /// The files as they were when the user picked them.
  workingTree,
}

/// The fingerprint a release was built from, to compare the code with.
class Baseline {
  const Baseline({
    required this.appId,
    required this.version,
    required this.source,
    required this.fingerprint,
    required this.createdAt,
    this.ref,
    this.commit,
    this.profile,
    this.flutterVersion,
  });

  final String appId;

  /// The release version, such as `1.2.0+5`.
  final String version;
  final BaselineSource source;
  final Fingerprint fingerprint;
  final DateTime createdAt;

  /// The tag or commit for [BaselineSource.gitRef].
  final String? ref;

  /// The commit the files were at, when known.
  final String? commit;

  /// The build the release used, for releases made in Lumide.
  final BuildProfile? profile;
  final String? flutterVersion;

  /// "release 1.2.0+5 (tag v1.2.0+5)".
  String get label => switch (source) {
        BaselineSource.lumideRelease => 'release $version',
        BaselineSource.gitRef => 'release $version ($ref)',
        BaselineSource.workingTree => 'release $version',
      };

  /// Where the fingerprint came from, for a tooltip.
  String get origin => switch (source) {
        BaselineSource.lumideRelease => 'released from Lumide',
        BaselineSource.gitRef => 'built from $ref',
        BaselineSource.workingTree => 'the code as it was when you picked it',
      };

  Map<String, Object?> toJson() => {
        'appId': appId,
        'version': version,
        'source': source.name,
        'fingerprint': fingerprint.toJson(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (ref != null) 'ref': ref,
        if (commit != null) 'commit': commit,
        if (profile case final profile?) 'profile': profile.toJson(),
        if (flutterVersion != null) 'flutterVersion': flutterVersion,
      };

  static Baseline? fromJson(Object? json) {
    if (json
        case {
              'appId': final String appId,
              'version': final String version,
              'source': final String source,
              'createdAt': final String createdAt,
            } &&
            final Map map) {
      final fingerprint = Fingerprint.fromJson(map['fingerprint']);
      final kind = BaselineSource.values.asNameMap()[source];
      if (fingerprint == null || kind == null) {
        return null;
      }
      return Baseline(
        appId: appId,
        version: version,
        source: kind,
        fingerprint: fingerprint,
        createdAt: DateTime.tryParse(createdAt) ?? DateTime.now(),
        ref: map['ref'] as String?,
        commit: map['commit'] as String?,
        profile: BuildProfile.fromJson(map['profile']),
        flutterVersion: map['flutterVersion'] as String?,
      );
    }
    return null;
  }
}
