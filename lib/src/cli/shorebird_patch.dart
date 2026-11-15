/// A patch of a release, as `shorebird patches list --json` prints it.
class ShorebirdPatch {
  const ShorebirdPatch({
    required this.number,
    required this.track,
    this.isRolledBack = false,
    this.rolloutPercentage = 100,
    this.createdAt,
  });

  final int number;

  /// The track devices get it from, such as `staging` or `stable`.
  final String track;
  final bool isRolledBack;

  /// The share of the track's devices that get it.
  final num rolloutPercentage;
  final DateTime? createdAt;

  static ShorebirdPatch? fromJson(Object? json) => switch (json) {
        {'number': final int number} && final Map map => ShorebirdPatch(
            number: number,
            track: switch (map['channel'] ?? map['track']) {
              final String track => track,
              _ => '',
            },
            isRolledBack: map['is_rolled_back'] == true,
            rolloutPercentage: switch (map['rollout_percentage']) {
              final num percent => percent,
              _ => 100,
            },
            createdAt: switch (map['created_at']) {
              final String at => DateTime.tryParse(at),
              _ => null,
            },
          ),
        _ => null,
      };

  /// The patches in `shorebird patches list --json`'s data, newest first.
  static List<ShorebirdPatch> listFrom(Map<String, dynamic> data) {
    final patches = switch (data['patches']) {
      final List list => list.map(fromJson).nonNulls.toList(),
      _ => <ShorebirdPatch>[],
    };
    patches.sort((a, b) => b.number.compareTo(a.number));
    return patches;
  }

  /// Whether it reaches only part of its track's devices, so its rollout
  /// can go up.
  bool get isRollingOut =>
      !isRolledBack && track.isNotEmpty && rolloutPercentage < 100;

  /// Its rollout, such as `25%` or `12.5%`.
  String get rolloutLabel => switch (rolloutPercentage) {
        final percent when percent == percent.roundToDouble() =>
          '${percent.round()}%',
        final percent => '$percent%',
      };

  /// Where it stands, such as `staging`, `stable · 25%` or `rolled back`.
  String get state => switch ((isRolledBack, rolloutPercentage < 100)) {
        (true, _) => 'rolled back',
        (false, true) => '$track · $rolloutLabel',
        (false, false) => track,
      };
}
