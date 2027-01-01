import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/git_repo.dart';

void main() {
  late ScratchProject project;

  setUp(() async => project = await ScratchProject.create());
  tearDown(() => project.dispose());

  test('a changed file gets a new hash; unchanged ones keep theirs', () async {
    project
      ..write('pubspec.yaml', 'name: app\n')
      ..write('ios/Podfile', 'a\n')
      ..write('android/build.gradle', 'b\n');
    await project.commit('One');
    final reader = FingerprintReader(project.root, git: project.git);

    final first = await reader.read();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    project.write('ios/Podfile', 'changed\n');
    final second = await reader.read();

    expect(
      second.changesSince(first).map((change) => change.name),
      ['ios/Podfile'],
    );
    expect(
      second.entries['native:ios/Podfile'],
      (await FingerprintReader(project.root).read())
          .entries['native:ios/Podfile'],
    );
  });

  test('without git, skips build folders and links, and deep asset folders',
      () async {
    final outside = await io.Directory.systemTemp.createTemp('outside_');
    addTearDown(() => outside.deleteSync(recursive: true));
    io.File(p.join(outside.path, 'Plugin.swift')).writeAsStringSync('x');

    final plain = await ScratchProject.create(git: false);
    addTearDown(plain.dispose);
    plain
      ..write('pubspec.yaml', 'name: app\nflutter:\n  assets:\n    - assets/\n')
      ..write('ios/Podfile', 'a')
      ..write('ios/Pods/Manifest.lock', 'b')
      ..write('android/.gradle/cache.bin', 'c')
      ..write('assets/a.png', 'd')
      ..write('assets/2.0x/a.png', 'e')
      ..write('assets/raw/deep/b.png', 'f');
    io.Link(p.join(plain.root, 'ios', '.symlinks')).createSync(outside.path);
    io.Link(p.join(plain.root, 'ios', 'linked')).createSync(outside.path);

    final fingerprint = await FingerprintReader(plain.root).read();

    expect(fingerprint.entries.keys, {
      'native:ios/Podfile',
      'asset:assets/a.png',
      'asset:assets/2.0x/a.png',
    });
  });

  test('a large file hashes in chunks to the id git gives it', () async {
    final bytes = List.generate(3 * 1024 * 1024, (index) => index % 251);
    final file = io.File(p.join(project.root, 'big.bin'))
      ..writeAsBytesSync(bytes);

    final hashed = await project.run(['hash-object', file.path]);

    expect(await FingerprintReader.blobIdOf(file), hashed.stdout.trim());
    expect(FingerprintReader.blobId(bytes), hashed.stdout.trim());
    expect(
      await FingerprintReader.blobIdOf(io.File('${file.path}.missing')),
      isNull,
    );
  });

  test('a ref that looks like an option is never passed to git', () async {
    final reader = FingerprintReader(project.root, git: project.git);

    expect(await reader.readAt('--output=/tmp/x'), isNull);
    expect(await reader.readAt(''), isNull);
  });

  test('saves made together all land, through a temporary file', () async {
    final path = p.join(project.root, 'store', 'baselines.json');
    final store = BaselineStore(path);

    await Future.wait([
      for (var index = 0; index < 5; index++)
        store.save(
          '/app',
          Baseline(
            appId: 'app',
            version: '1.0.$index+1',
            source: BaselineSource.workingTree,
            fingerprint: const Fingerprint({}),
            createdAt: DateTime(2026),
          ),
        ),
      store.setFlag('/app', flagPatched),
    ]);

    final reloaded = BaselineStore(path);
    for (var index = 0; index < 5; index++) {
      expect(reloaded.find('/app', 'app', '1.0.$index+1'), isNotNull);
    }
    expect(reloaded.flag('/app', flagPatched), isTrue);
    expect(io.File('$path.tmp').existsSync(), isFalse);
  });

  test(
      'a clean patch adopts only its platforms, assets it did not ship and, '
      'for all, packages', () {
    const baseline = Fingerprint({
      'native:android/a.kt': '1',
      'native:ios/b.swift': '1',
      'asset:assets/c.png': '1',
      'package:camera': '1.0.0',
    });
    const current = Fingerprint({
      'native:android/a.kt': '2',
      'native:ios/b.swift': '2',
      'asset:assets/c.png': '2',
      'package:camera': '2.0.0',
    });

    final androidOnly = PatchabilityService.adoptedEntries(
      baseline,
      current,
      platforms: ['android'],
      everyPlatform: false,
      assets: false,
    );
    final everything = PatchabilityService.adoptedEntries(
      baseline,
      current,
      platforms: ['android', 'ios'],
      everyPlatform: true,
      assets: true,
    );

    expect(androidOnly.entries, {
      'native:android/a.kt': '2',
      'native:ios/b.swift': '1',
      'asset:assets/c.png': '1',
      'package:camera': '1.0.0',
    });
    expect(everything.entries, current.entries);
  });
}
