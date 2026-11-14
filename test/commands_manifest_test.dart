import 'dart:io' as io;

import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('plugin.yaml lists every command with its title', () {
    final manifest = loadYaml(io.File('plugin.yaml').readAsStringSync());
    final listed = {
      for (final command in manifest['contributes']['commands'] as YamlList)
        command['id'] as String: command['title'] as String,
    };

    expect(listed, shorebirdCommandTitles);
  });

  test('the status bar logo ships with the plugin', () {
    expect(io.File(assetLogoSolid).existsSync(), isTrue);
  });
}
