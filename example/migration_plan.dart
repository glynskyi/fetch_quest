import 'dart:io';

import 'package:yaml/yaml.dart';

// Run from a Fetch Quest checkout. Only the supplied build.yaml is read.
void main(List<String> args) {
  final (status, message) = previewFile(args);
  (status == 0 ? stdout : stderr).writeln(message);
  exitCode = status;
}

/// Returns the exit status and the only message safe to print.
(int, String) previewFile(List<String> args) {
  if (args.length != 1) {
    return (
      64,
      'Usage: dart run example/migration_plan.dart PATH_TO_BUILD_YAML',
    );
  }
  try {
    return (0, migrationPlan(File(args.single).readAsStringSync()));
  } on IOException {
    return (1, 'Could not read the local build configuration.');
  } on FormatException {
    return (
      1,
      'Cannot preview this configuration. Review the migration guide.',
    );
  }
}

const _builderNames = {
  'graphql_codegen',
  'graphql_codegen:graphql_codegen',
  'graphql_codegen|graphql_codegen',
};

const _options = {
  'assetsPath',
  'scalars',
  'enums',
  'clients',
  'addTypename',
  'addTypenameExcludedPaths',
  'outputDirectory',
  'generatedFileHeader',
  'namingSeparator',
  'extraKeywords',
  'disableContextReplacement',
  'disableCopyWithGeneration',
  'allowMissingNullableKeysInFromJson',
  'setOperationName',
  'EXPERIMENTAL_enable_input_builders',
};

Never _unsupported() =>
    throw const FormatException('Unsupported configuration.');

/// Returns provisional YAML with manual review notes as comments.
///
/// Use predefined strings for every printed value. Even file names, YAML
/// warnings and invalid keys can contain sensitive data.
String migrationPlan(String source) {
  final warnings = yamlWarningCallback;
  try {
    yamlWarningCallback = (_, [span]) => _unsupported();
    final root = loadYamlNode(source);
    if (root is! YamlMap || root.containsKey('global_options')) _unsupported();
    final targets = root['targets'];
    if (targets is! YamlMap || targets.length != 1) _unsupported();
    final target = targets[r'$default'];
    if (target is! YamlMap || target.containsKey('sources')) _unsupported();
    final builders = target['builders'];
    if (builders is! YamlMap) _unsupported();
    final names = _builderNames.where(builders.containsKey);
    if (names.length != 1) _unsupported();
    final builder = builders[names.single];
    const valid = {'enabled', 'generate_for', 'options'};
    if (builder is! YamlMap ||
        !builder.keys.every(valid.contains) ||
        (builder.containsKey('enabled') && builder['enabled'] != true)) {
      _unsupported();
    }
    final options = builder['options'] ?? const <String, Object?>{};
    if (options is! Map || !options.keys.every(_options.contains)) {
      _unsupported();
    }
    return _preview(options, filtered: builder.containsKey('generate_for'));
  } on YamlException {
    _unsupported();
  } finally {
    yamlWarningCallback = warnings;
  }
}

String _preview(Map<Object?, Object?> options, {required bool filtered}) {
  const defaultGlob = 'lib/**{.graphql,.gql,.graphqls}';
  final assets = options['assetsPath'] ?? defaultGlob;
  if (assets is! String) _unsupported();
  final pattern = RegExp(
    r'^((?:[A-Za-z0-9_-]+/)+)(\*|\*\*|\*\*/\*)\.(graphql|gql)$',
  ).firstMatch(assets);
  if (pattern == null && assets != defaultGlob) _unsupported();
  final directory = switch (pattern?[1]) {
    'lib/' => 'lib/',
    'lib/books/' => 'lib/books/',
    'lib/api/' => 'lib/api/',
    _ => 'lib/graphql/',
  };
  final glob = pattern?[2] == '*' ? '*' : '**/*';
  final suffix = pattern?[3] == 'gql' ? 'gql' : 'graphql';
  return [
    '# Draft for lib/api.fetch_quest.yaml. Verify every path before use.',
    if (directory != pattern?[1])
      '# Replace lib/graphql/ with your source directory.',
    'schema: ${directory}schema.graphql',
    "operations: ['$directory$glob.$suffix']",
    if (assets == defaultGlob)
      '# Add a .gql pattern if needed. Each pattern must match a document.',
    if (filtered)
      '# Reconcile generate_for filters and shared fragments manually.',
    if (options.containsKey('scalars')) ...[
      '# Port scalar types, imports and JSON hooks to codecs before enabling.',
      '# scalars: lib/scalars.yaml',
    ],
    if (options.containsKey('enums')) ...[
      '# Review enum converters and fallback values. To keep raw values, try',
      '# unknown_enums: preserve',
    ],
    if (options.containsKey('clients'))
      '# Replace generated client helpers and Flutter widgets by hand.',
    '# Review __typename, cache keys and field exclusions in outgoing requests.',
    '# Compare operation names, null handling, input builders and copyWith calls.',
    '# Review output paths, naming, imports and any custom generated headers.',
  ].join('\n');
}
