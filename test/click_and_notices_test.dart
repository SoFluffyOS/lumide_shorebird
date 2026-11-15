import 'package:lumide_shorebird/lumide_shorebird.dart';
import 'package:test/test.dart';

void main() {
  group('atClick', () {
    test('keeps the click through awaits', () async {
      Map<String, int>? seen;
      await atClick({
        'position': {'x': 10.6, 'y': 20},
      }, () async {
        await Future<void>.delayed(Duration.zero);
        seen = clickPosition;
      });

      expect(seen, {'x': 10, 'y': 20});
      expect(clickPosition, isNull);
    });

    test('passes the click on to a command started without one', () async {
      Map<String, dynamic>? inner;
      await atClick({
        'position': {'x': 1, 'y': 2},
      }, () async {
        inner = clickArgs;
        await atClick(null, () async {
          expect(clickPosition, {'x': 1, 'y': 2});
        });
      });

      expect(inner, {
        'position': {'x': 1, 'y': 2},
      });
    });

    test('has no click from the command palette', () async {
      await atClick(null, () async {
        expect(clickPosition, isNull);
        expect(clickArgs, isEmpty);
      });
    });
  });

  test('a toast takes one short line', () {
    expect(Notices.fitsToast('Signed out of Shorebird.'), isTrue);
    expect(Notices.fitsToast('a' * (Notices.toastLength + 1)), isFalse);
    expect(Notices.fitsToast('The release failed.\n\nBecause…'), isFalse);
  });

  test("the template's main.dart keeps the Material import Flutter wrote", () {
    expect(
      materialImportOf("import 'package:material_ui/material_ui.dart';\n"),
      'package:material_ui/material_ui.dart',
    );
    expect(
      materialImportOf("import 'package:flutter/material.dart';\n"),
      'package:flutter/material.dart',
    );
    expect(materialImportOf('void main() {}'), 'package:flutter/material.dart');

    final main = templateMain('package:material_ui/material_ui.dart');
    expect(main, startsWith("import 'package:material_ui/material_ui.dart';"));
    expect(main, contains('class CodePushCard'));
    expect(main, isNot(contains('{{')));
  });
}
