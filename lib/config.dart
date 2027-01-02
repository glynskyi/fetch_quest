/// Loading a Fetch Quest project from files or a build system's asset graph.
library;

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import 'generator.dart';
import 'src/compiler/diagnostics.dart' as diagnostics;
import 'src/compiler/inspection.dart';
import 'src/compiler/scalars.dart';
import 'src/validation_failure.dart';

export 'src/compiler/inspection.dart'
    show
        FixtureIssue,
        InputChange,
        InputDefinition,
        OperationChange,
        OutputChange,
        OutputSeverity,
        ProjectInspection;

/// One schema and the complete set of documents for one Dart library.
///
/// Use [load] to resolve a package-relative manifest. This library performs
/// no filesystem I/O itself.
final class FetchQuestProject {
  FetchQuestProject._(
    this.outputPath,
    this.inputPaths,
    this.scalarMappingPath,
    this._schemaName,
    this._schema,
    this._documents,
    this._scalars,
    this._policy,
    this._allowDeprecatedImplementations,
    this._addCacheKeys,
    this._cacheKeys,
  );

  /// The output beside the manifest, with suffix `.fetch_quest.dart`.
  final String outputPath;

  /// All input files, including the manifest, schema and scalar mapping.
  final List<String> inputPaths;

  /// The package-relative scalar mapping file, or null if none was specified.
  final String? scalarMappingPath;

  /// One-based line and column of [name]'s key in [scalarMappingPath].
  /// Returns null if the project does not map that scalar.
  ({int line, int column})? scalarMappingLocation(String name) =>
      _scalars.scalarMappingLocation(name);

  final String _schemaName;
  final String _schema;
  final Map<String, String> _documents;
  final Map<String, ScalarMapping> _scalars;
  final UnknownEnumPolicy _policy;
  final bool _allowDeprecatedImplementations;
  final bool _addCacheKeys;
  final Map<String, List<String>> _cacheKeys;

  /// The number of distinct document files, including shared fragments.
  int get documentCount => _documents.length;

  /// Reads a `*.fetch_quest.yaml` manifest and all the sources it names.
  ///
  /// [read] receives normalized package-relative paths with forward slashes.
  /// [find] must return package-relative file paths without `..` segments.
  /// Both slash styles, repeated separators and `.` segments are normalized
  /// before matching, excluding inputs and deduplicating files.
  /// A backslash always separates path components, even on POSIX.
  /// Each operation pattern must match at least one document besides the
  /// schema. Overlapping patterns load a file once, in filename order.
  ///
  /// This local finder runs from the package root and uses the platform's
  /// path syntax for listing. Import `dart:io`, `package:glob/glob.dart`
  /// and `package:glob/list_local_fs.dart`.
  ///
  /// ```dart
  /// find: (glob) => Glob(glob.pattern, caseSensitive: true)
  ///     .list(followLinks: false)
  ///     .where((entity) => entity is File)
  ///     .map((file) => file.path),
  /// ```
  static Future<FetchQuestProject> load(
    String manifest, {
    required Future<String> Function(String path) read,
    required Stream<String> Function(Glob pattern) find,
  }) async {
    Never fail(String message) => throw ValidationFailure(
      '$manifest: $message',
      ValidationCode.invalidConfig,
      file: manifest,
    );
    String path(Object? value, String key, {bool pattern = false}) {
      if (value is! String ||
          value.trim() != value ||
          value.contains(RegExp(r'[:\\\x00-\x1f{}\[\]]')) ||
          (!pattern && value.contains(RegExp(r'[*?]'))) ||
          value.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
        fail(
          'Expected a package-relative path for "$key" using forward slashes.',
        );
      }
      return value;
    }

    const suffix = '.fetch_quest.yaml';
    path(manifest, 'manifest');
    if (!manifest.endsWith(suffix) || p.posix.basename(manifest) == suffix) {
      fail('Use a manifest named <name>$suffix.');
    }
    final output = p.posix.setExtension(manifest, '.dart');
    final root = _yaml(
      await read(manifest),
      manifest,
      ValidationCode.invalidConfig,
    );
    if (root is! YamlMap) fail('Expected a YAML map.');
    const keys = {
      'schema',
      'operations',
      'scalars',
      'unknown_enums',
      'allow_deprecated_implementations',
      'add_cache_keys',
      'cache_keys',
    };
    for (final key in root.keys) {
      if (!keys.contains(key)) fail('Unknown option "$key".');
    }
    final schemaName = path(root['schema'], 'schema');
    final mapping = root.containsKey('scalars')
        ? path(root['scalars'], 'scalars')
        : null;
    final inputs = {manifest, schemaName, ?mapping};
    if (inputs.length != (mapping == null ? 2 : 3) || inputs.contains(output)) {
      fail('Manifest, schema, scalar mapping and output must be distinct.');
    }
    final policy = switch (root['unknown_enums']) {
      null when !root.containsKey('unknown_enums') => UnknownEnumPolicy.reject,
      'reject' => UnknownEnumPolicy.reject,
      'preserve' => UnknownEnumPolicy.preserve,
      _ => fail('Use "reject" or "preserve" for "unknown_enums".'),
    };
    bool flag(String name) => switch (root[name]) {
      null when !root.containsKey(name) => false,
      final bool value => value,
      _ => fail('Use true or false for "$name".'),
    };

    final allowDeprecatedImplementations = flag(
      'allow_deprecated_implementations',
    );
    final addCacheKeys = flag('add_cache_keys');
    final cacheKeys = <String, List<String>>{};
    if (root.containsKey('cache_keys')) {
      final keys = root['cache_keys'];
      if (keys is! YamlMap) {
        fail('Expected a map of object names to field lists in "cache_keys".');
      }
      for (final entry in keys.entries) {
        final type = entry.key;
        final fields = entry.value;
        if (type is! String ||
            fields is! YamlList ||
            fields.any((field) => field is! String)) {
          fail(
            'Each "cache_keys" entry needs an object name and a list of field names.',
          );
        }
        cacheKeys[type] = fields.cast<String>().toList(growable: false);
      }
    }
    final operations = root['operations'];
    if (operations is! YamlList || operations.isEmpty) {
      fail(
        'Expected a non-empty list of operation paths or globs in "operations".',
      );
    }
    final patterns = <String>{};
    for (final value in operations) {
      final pattern = path(value, 'operations', pattern: true);
      if (!pattern.endsWith('.graphql') && !pattern.endsWith('.gql')) {
        fail('Operation patterns must end in .graphql or .gql: $pattern');
      }
      patterns.add(pattern);
    }

    final schema = await read(schemaName);
    final scalars = mapping == null
        ? const <String, ScalarMapping>{}
        : parseScalarMappings(await read(mapping), sourceName: mapping);
    final paths = <String>{};
    for (final pattern in patterns) {
      var matched = false;
      final glob = Glob(pattern, context: p.posix);
      await for (final result in find(glob)) {
        final relative = result.replaceAll('\\', '/');
        // Check before normalizing so a parent segment cannot disappear.
        if (relative.startsWith('/') ||
            relative.contains(RegExp(r'[:\x00-\x1f]')) ||
            relative.split('/').contains('..')) {
          fail('Expected a package-relative path from find, got "$result".');
        }
        final file = p.posix.normalize(relative);
        // Asset discovery can be case-insensitive on Windows.
        if (inputs.contains(file) || !glob.matches(file)) continue;
        matched = true;
        paths.add(file);
      }
      if (!matched) fail('No operation files matched "$pattern".');
    }
    final documents = <String, String>{
      for (final file in paths.toList()..sort()) file: await read(file),
    };
    return FetchQuestProject._(
      output,
      List.unmodifiable([...inputs, ...documents.keys]),
      mapping,
      schemaName,
      schema,
      documents,
      scalars,
      policy,
      allowDeprecatedImplementations,
      addCacheKeys,
      cacheKeys,
    );
  }

  /// Validates the schema, mapped scalars and all documents without emitting Dart.
  /// [onWarning] receives diagnostics about missing introspection metadata.
  /// [onScalarRisk] audits nullable scalar inputs as in [validateSources].
  /// [onCacheRisk] reports missing cache fields in the executable documents.
  /// [onCacheKeyAdvice] reports missing custom scalar IDs as in [validateSources].
  /// [onCacheKeyUsage] reports key declarations and policies as in [validateSources].
  /// [onCacheObject] includes nested objects that have no declared key.
  /// [onCacheKeyCoverage] reports their selection at each response path.
  /// [onCacheKeyOrigin], [onOperationDocument] and [onOperationError] follow
  /// the same reporting rules as [validateSources].
  ValidationSummary validate({
    void Function(String)? onWarning,
    void Function(ScalarEncodingRisk risk)? onScalarRisk,
    void Function(CacheSelectionRisk risk)? onCacheRisk,
    void Function(CacheKeyAdvice advice)? onCacheKeyAdvice,
    void Function(CacheObject object)? onCacheObject,
    void Function(CacheKeyUsage usage)? onCacheKeyUsage,
    void Function(CacheKeyCoverage coverage)? onCacheKeyCoverage,
    void Function(CacheKeyCoverage coverage, CacheKeyOrigin origin)?
    onCacheKeyOrigin,
    void Function(String operation, FormatException error)? onOperationError,
    void Function(String operation, String document)? onOperationDocument,
  }) => validateSources(
    onWarning: onWarning,
    onScalarRisk: onScalarRisk,
    onCacheRisk: onCacheRisk,
    onCacheKeyAdvice: onCacheKeyAdvice,
    onCacheObject: onCacheObject,
    onCacheKeyUsage: onCacheKeyUsage,
    onCacheKeyCoverage: onCacheKeyCoverage,
    onCacheKeyOrigin: onCacheKeyOrigin,
    onOperationError: onOperationError,
    onOperationDocument: onOperationDocument,
    schema: _schema,
    schemaName: _schemaName,
    documents: _documents,
    scalars: _scalars,
    allowDeprecatedImplementations: _allowDeprecatedImplementations,
    addCacheKeys: _addCacheKeys,
    cacheKeys: _cacheKeys,
  );

  /// Validates and prepares this project for offline fixture and migration checks.
  ///
  /// Reuse the result across fixtures to avoid recompiling the same schema.
  ProjectInspection inspect({void Function(String)? onWarning}) =>
      inspectProject(
        schema: _schema,
        schemaName: _schemaName,
        documents: _documents,
        scalars: _scalars,
        rejectUnknownEnums: _policy == UnknownEnumPolicy.reject,
        allowDeprecatedImplementations: _allowDeprecatedImplementations,
        addCacheKeys: _addCacheKeys,
        cacheKeys: _cacheKeys,
        onWarning: onWarning,
      );

  /// Lists fields selected by [previous] whose declarations no longer exist
  /// in this schema. Useful when removed fields prevent [inspect] from
  /// compiling the new operations. This does not validate those operations.
  List<({String operation, OutputChange output})> removedFieldsSince(
    ProjectInspection previous,
  ) => removedSchemaFields(
    previous,
    _schema,
    _schemaName,
    allowDeprecatedImplementations: _allowDeprecatedImplementations,
  );

  /// Validates the complete project and returns the generated Dart library.
  /// [onWarning] receives diagnostics about missing introspection metadata.
  String generate({void Function(String)? onWarning}) => generateSources(
    onWarning: onWarning,
    schema: _schema,
    schemaName: _schemaName,
    documents: _documents,
    scalars: _scalars,
    allowDeprecatedImplementations: _allowDeprecatedImplementations,
    addCacheKeys: _addCacheKeys,
    cacheKeys: _cacheKeys,
    unknownEnums: _policy,
  );
}

YamlNode _yaml(String source, String path, ValidationCode code) {
  try {
    return loadYamlNode(source, sourceUrl: Uri.file(path));
  } on YamlException catch (error) {
    if (code == ValidationCode.invalidScalarMapping) {
      diagnostics.fail(
        'Invalid scalar mapping YAML.',
        code: code,
        path: path,
        location: error.span?.start,
      );
    }
    throw ValidationFailure(
      '$path: $error',
      code,
      file: path,
      location: error.span?.start,
    );
  }
}

// FileLocation retains the entire YAML document, including all codec values.
SourceLocation _keyLocation(YamlNode node) {
  final start = node.span.start;
  return SourceLocation(start.offset, line: start.line, column: start.column);
}

/// Parses the scalar-mapping YAML shared by both generation workflows.
Map<String, ScalarMapping> parseScalarMappings(
  String source, {
  String sourceName = 'scalars.yaml',
}) {
  const code = ValidationCode.invalidScalarMapping;
  final root = _yaml(source, sourceName, code);
  if (root is! YamlMap || root['scalars'] is! YamlMap || root.length != 1) {
    final keys = root is YamlMap
        ? root.nodes.keys.cast<YamlNode>()
        : const <YamlNode>[];
    final key =
        keys.where((node) => node.value != 'scalars').firstOrNull ??
        keys.firstOrNull;
    diagnostics.fail(
      'Expected a top-level "scalars" map.',
      code: code,
      path: sourceName,
      location: (key ?? root).span.start,
    );
  }
  final mappings = <String, ScalarMapping>{};
  for (final entry in (root['scalars'] as YamlMap).nodes.entries) {
    final node = entry.key as YamlNode;
    final name = node.value;
    final start = _keyLocation(node);
    if (name is! String || !scalarName.hasMatch(name)) {
      diagnostics.fail(
        'Expected a scalar name and mapping.',
        code: code,
        path: sourceName,
        location: start,
      );
    }
    final settings = <String, SourceLocation>{};
    Never fail(String message, [SourceLocation? at]) => diagnostics.fail(
      message,
      code: code,
      path: sourceName,
      location: at ?? start,
      scalar: name,
    );
    final props = entry.value;
    if (props is! YamlMap) {
      fail('Expected a scalar name and mapping.');
    }
    const keys = {
      'type',
      'import',
      'typeImport',
      'fromJsonFunctionName',
      'toJsonFunctionName',
      'rejectNullEncoding',
      'wireFormat',
    };
    for (final keyNode in props.nodes.keys.cast<YamlNode>()) {
      final key = keyNode.value;
      final location = _keyLocation(keyNode);
      if (key is! String || !scalarName.hasMatch(key)) {
        fail('Unknown setting for scalar "$name".', location);
      }
      if (!keys.contains(key)) {
        fail('Unknown setting "$key" for scalar "$name".', location);
      }
      settings[key] = location;
    }

    String read(String key) {
      final value = props[key];
      if (value is String && value.isNotEmpty) return value;
      fail('Expected a string for scalars.$name.$key.', settings[key]);
    }

    mappings[name] = YamlScalarMapping(
      name: name,
      file: sourceName,
      key: start,
      settings: settings,
      type: read('type'),
      import: read('import'),
      typeImport: props.containsKey('typeImport') ? read('typeImport') : null,
      fromJsonFunctionName: read('fromJsonFunctionName'),
      toJsonFunctionName: read('toJsonFunctionName'),
      wireFormat: switch (props['wireFormat']) {
        null when !props.containsKey('wireFormat') => null,
        'HH:mm' => ScalarWireFormat.hourMinute,
        _ => fail(
          'Expected HH:mm for scalars.$name.wireFormat.',
          settings['wireFormat'],
        ),
      },
      rejectNullEncoding: switch (props['rejectNullEncoding']) {
        null when !props.containsKey('rejectNullEncoding') => false,
        final bool enabled => enabled,
        _ => fail(
          'Expected true or false for scalars.$name.rejectNullEncoding.',
          settings['rejectNullEncoding'],
        ),
      },
    );
  }
  return mappings;
}
