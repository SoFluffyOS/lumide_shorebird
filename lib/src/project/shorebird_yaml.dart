import 'dart:math';

import 'package:lumide_api/lumide_api.dart';
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

/// A project's `shorebird.yaml`, and what is wrong with it.
class ShorebirdYaml {
  const ShorebirdYaml({
    this.appId,
    this.flavors = const {},
    this.baseUrl,
    this.autoUpdate,
    this.problems = const [],
  });

  /// The app ID, used without a flavor.
  final String? appId;

  /// Each flavor's app ID.
  final Map<String, String> flavors;
  final String? baseUrl;
  final bool? autoUpdate;
  final List<LumideDiagnostic> problems;

  /// The app ID for [flavor]: its own, else [appId], as Shorebird picks it.
  String? appIdFor(String? flavor) => switch (flavor) {
        final flavor? when flavors.containsKey(flavor) => flavors[flavor],
        _ => appId,
      };

  static const knownKeys = {
    'app_id',
    'flavors',
    'base_url',
    'auto_update',
    'patch_verification',
  };

  static const _patchVerifications = {'strict', 'install_only'};

  /// Reads [source], with a problem for anything Shorebird would reject.
  static ShorebirdYaml parse(String source) {
    final YamlNode root;
    try {
      root = loadYamlNode(source);
    } on YamlException catch (error) {
      return ShorebirdYaml(
        problems: [
          _problem(
            'shorebird.yaml is not valid YAML: ${error.message}',
            error.span ?? SourceFile.fromString(source).span(0, 0),
          ),
        ],
      );
    }

    if (root is! YamlMap) {
      return ShorebirdYaml(
        problems: [
          _problem(
            'shorebird.yaml needs an app_id. Run Shorebird: Init to create '
            'the app and write it.',
            root.span,
          ),
        ],
      );
    }

    final problems = <LumideDiagnostic>[];
    for (final key in root.nodes.keys.whereType<YamlScalar>()) {
      final name = '${key.value}';
      if (knownKeys.contains(name)) {
        continue;
      }
      final hint = switch (closestKey(name)) {
        final match? => ' Did you mean $match?',
        _ => '',
      };
      problems.add(
        _problem("Shorebird doesn't know the key $name.$hint", key.span),
      );
    }

    final appIdNode = root.nodes['app_id'];
    final appId = switch (appIdNode?.value) {
      final String value when value.trim().isNotEmpty => value.trim(),
      _ => null,
    };
    if (appId == null) {
      problems.add(
        _problem(
          switch (appIdNode) {
            null => 'shorebird.yaml needs an app_id. Run Shorebird: Init to '
                'create the app and write it.',
            _ => 'app_id must be the app ID from the Shorebird console.',
          },
          (appIdNode ?? root).span,
        ),
      );
    }

    final flavors = <String, String>{};
    switch (root.nodes['flavors']) {
      case null:
        break;
      case final YamlMap map:
        for (final MapEntry(:key, :value) in map.nodes.entries) {
          final flavor = '${(key as YamlNode).value}';
          if (value.value case final String id when id.trim().isNotEmpty) {
            flavors[flavor] = id.trim();
            continue;
          }
          problems.add(
            _problem(
              'Flavor $flavor needs its app ID from the Shorebird console.',
              value.span,
            ),
          );
        }
      case final node:
        problems.add(
          _problem(
            'flavors maps each flavor to its app ID, such as dev: <app id>.',
            node.span,
          ),
        );
    }

    final baseUrlNode = root.nodes['base_url'];
    final baseUrl = baseUrlNode?.value;
    if (baseUrlNode != null && !_isHttpUrl(baseUrl)) {
      problems.add(
        _problem('base_url must be an http or https URL.', baseUrlNode.span),
      );
    }

    final autoUpdateNode = root.nodes['auto_update'];
    final autoUpdate = autoUpdateNode?.value;
    if (autoUpdateNode != null && autoUpdate is! bool) {
      problems.add(
        _problem('auto_update must be true or false.', autoUpdateNode.span),
      );
    }

    final verificationNode = root.nodes['patch_verification'];
    if (verificationNode != null &&
        !_patchVerifications.contains(verificationNode.value)) {
      problems.add(
        _problem(
          'patch_verification must be strict or install_only.',
          verificationNode.span,
        ),
      );
    }

    return ShorebirdYaml(
      appId: appId,
      flavors: flavors,
      baseUrl: switch (baseUrl) {
        final String url when _isHttpUrl(url) => url,
        _ => null,
      },
      autoUpdate: switch (autoUpdate) {
        final bool value => value,
        _ => null,
      },
      problems: problems,
    );
  }

  /// The known key [name] was likely meant to be: the same letters without
  /// `_` and `-`, or one or two typos away.
  static String? closestKey(String name) {
    String bare(String key) =>
        key.toLowerCase().replaceAll('_', '').replaceAll('-', '');

    for (final key in knownKeys) {
      if (bare(key) == bare(name)) {
        return key;
      }
    }
    for (final key in knownKeys) {
      if (_distance(bare(key), bare(name)) <= 2) {
        return key;
      }
    }
    return null;
  }

  static bool _isHttpUrl(Object? value) => switch (value) {
        final String url => switch (Uri.tryParse(url)) {
            final uri? => (uri.isScheme('http') || uri.isScheme('https')) &&
                uri.host.isNotEmpty,
            null => false,
          },
        _ => false,
      };

  static int _distance(String a, String b) {
    var previous = List.generate(b.length + 1, (index) => index);
    for (var i = 1; i <= a.length; i++) {
      final current = [i, ...List.filled(b.length, 0)];
      for (var j = 1; j <= b.length; j++) {
        final cost = switch (a[i - 1] == b[j - 1]) {
          true => 0,
          false => 1,
        };
        current[j] = [
          previous[j] + 1,
          current[j - 1] + 1,
          previous[j - 1] + cost,
        ].reduce(min);
      }
      previous = current;
    }
    return previous[b.length];
  }
}

LumideDiagnostic _problem(String message, SourceSpan span) =>
    diagnosticAt(message, span);

/// A [severity] diagnostic over [span].
LumideDiagnostic diagnosticAt(
  String message,
  SourceSpan span, {
  LumideDiagnosticSeverity severity = LumideDiagnosticSeverity.error,
}) =>
    LumideDiagnostic(
      message: message,
      startLine: span.start.line,
      startColumn: span.start.column,
      endLine: span.end.line,
      endColumn: span.end.column,
      severity: severity,
      source: 'shorebird',
    );
