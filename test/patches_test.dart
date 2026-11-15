import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('reads patches as `shorebird patches list --json` prints them', () {
    final patches = ShorebirdPatch.listFrom({
      'patches': [
        {
          'id': 807846,
          'number': 1,
          'channel': 'staging',
          'is_rolled_back': false,
          'created_at': '2026-11-15T06:21:41.051471Z',
          'rollout_percentage': 100.0,
        },
        {
          'number': 3,
          'channel': 'stable',
          'is_rolled_back': false,
          'rollout_percentage': 25.0,
        },
        {'number': 2, 'channel': 'stable', 'is_rolled_back': true},
        {'channel': 'stable'},
      ],
    });

    expect([for (final patch in patches) patch.number], [3, 2, 1]);
    expect([
      for (final patch in patches) patch.state
    ], [
      'stable · 25%',
      'rolled back',
      'staging',
    ]);
    expect(
        patches.last.createdAt, DateTime.utc(2026, 11, 15, 6, 21, 41, 51, 471));
  });

  test('only a patch on part of its track can raise its rollout', () {
    const rollingOut = ShorebirdPatch(
      number: 1,
      track: 'stable',
      rolloutPercentage: 12.5,
    );
    expect(rollingOut.isRollingOut, isTrue);
    expect(rollingOut.rolloutLabel, '12.5%');
    expect(rollingOut.state, 'stable · 12.5%');

    expect(
      const ShorebirdPatch(number: 2, track: 'stable').isRollingOut,
      isFalse,
    );
    expect(
      const ShorebirdPatch(
        number: 3,
        track: 'stable',
        rolloutPercentage: 25,
        isRolledBack: true,
      ).isRollingOut,
      isFalse,
    );
    expect(
      const ShorebirdPatch(number: 4, track: '', rolloutPercentage: 25)
          .isRollingOut,
      isFalse,
    );
    expect(
      const ShorebirdPatch(number: 5, track: 'stable', rolloutPercentage: 25.0)
          .rolloutLabel,
      '25%',
    );
  });

  test('offers only rollouts above the current one', () {
    expect(
      Pickers.rolloutSteps.where((step) => step > 25),
      [100, 50],
    );
  });

  test('offers tracks as staging, beta, stable, then the rest by name', () {
    expect(
      PatchesService.ordered({'stable', 'qa', 'staging', 'beta', 'internal'}),
      ['staging', 'beta', 'stable', 'internal', 'qa'],
    );
    expect(PatchesService.ordered({'stable'}), ['stable']);
  });

  test('keeps the staged patch until it is cleared', () async {
    final folder = await io.Directory.systemTemp.createTemp('store_');
    addTearDown(() => folder.delete(recursive: true));
    final path = p.join(folder.path, 'baselines.json');

    await BaselineStore(path).setStagedPatch(
      '/app',
      (release: '1.0.0+3', number: 1, track: 'staging'),
    );
    final reloaded = BaselineStore(path);
    expect(
      reloaded.stagedPatch('/app'),
      (release: '1.0.0+3', number: 1, track: 'staging'),
    );
    expect(reloaded.stagedPatch('/other'), isNull);

    await reloaded.setStagedPatch('/app', null);
    expect(BaselineStore(path).stagedPatch('/app'), isNull);
  });
}
