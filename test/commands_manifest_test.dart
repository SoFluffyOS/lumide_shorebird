import 'dart:convert';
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

  test('the template and snippets are where the manifest says', () {
    final manifest = loadYaml(io.File('plugin.yaml').readAsStringSync());
    final contributes = manifest['contributes'] as YamlMap;

    expect(
      (contributes['projectTemplates'] as YamlList).single['id'],
      ProjectTemplate.id,
    );
    expect(manifest['activation_events'],
        contains('onProjectTemplate:${ProjectTemplate.id}'));
    for (final snippet in contributes['snippets'] as YamlList) {
      final file = io.File(snippet['path'] as String);
      expect(file.existsSync(), isTrue);
      expect(jsonDecode(file.readAsStringSync()), isA<Map>());
    }
  });

  test('the status bar logo ships with the plugin', () {
    expect(io.File(assetLogoSolid).existsSync(), isTrue);
  });
}
