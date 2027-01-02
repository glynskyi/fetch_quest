import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/scalars.dart' show ScalarLocations;
import 'package:fetch_quest/src/validation_failure.dart';
import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart' show yamlWarningCallback;

import 'src/cache_consistency.dart';
import 'src/fetch_schema.dart';
import 'src/inspection.dart';
import 'src/validation.dart';

const _usage = '''
Usage:
  dart run fetch_quest check-fixture --config <manifest> --operation <name> --input <response.json> [--data-only] [--check-wire-formats] [--json]
  dart run fetch_quest compare-operations [--compare-defaults] [--compare-outputs] [--json | --github-actions] <before.fetch_quest.yaml> <after.fetch_quest.yaml>
  dart run fetch_quest check-cache [--expect-type Type] [--json] <reader.fetch_quest.yaml> [<writer.fetch_quest.yaml> ...]
  dart run fetch_quest fetch-schema --endpoint <url> --output <schema.json> [--token-env <name>] [--header-env Name=ENV_NAME] [--timeout-seconds <seconds>]
  dart run fetch_quest import-schema --input <snapshot.json> --output <schema.graphqls> [--check]
  dart run fetch_quest generate --config <name>.fetch_quest.yaml [--check]
  dart run fetch_quest validate --config <name>.fetch_quest.yaml [--json] [--audit-scalars] [--group-scalars] [--fail-on-scalar-risk] [--audit-cache] [--group-cache] [--cache-operations] [--fail-on-cache-risk] [--fail-on-cache-advice] [--fail-on-deprecated-cache-key] [--cache-origins] [--fail-on-disabled-cache-key] [--allow-disabled-cache-key Type] [--operation-hashes] [--all-errors]
  dart run fetch_quest generate --schema <file> --output <file> [--scalars <yaml>] [--unknown-enums reject|preserve] [--allow-deprecated-implementations] [--add-cache-keys] [--cache-key Type=field,...] [--check] <operations...>
  dart run fetch_quest validate --schema <file> [--scalars <yaml>] [--allow-deprecated-implementations] [--add-cache-keys] [--cache-key Type=field,...] [--json] [--audit-scalars] [--group-scalars] [--fail-on-scalar-risk] [--audit-cache] [--group-cache] [--cache-operations] [--fail-on-cache-risk] [--fail-on-cache-advice] [--fail-on-deprecated-cache-key] [--cache-origins] [--fail-on-disabled-cache-key] [--allow-disabled-cache-key Type] [--operation-hashes] [--all-errors] <operations...>

  check-cache            Compare object keys in queries, mutations and subscriptions
                         across one or more manifests sharing a cache.
  --compare-defaults     Check variable, input and omitted field argument defaults.
  --compare-outputs      Check selected response types, nullability and members.
  --github-actions       Emit compare-operations annotations for GitHub Actions.
  --check-wire-formats   Check declared scalar formats without invoking app codecs.
  --expect-type          Require this shared keyed object in check-cache. Repeatable.
  check-fixture          Check all missing response fields. Use --data-only for the inner map.
  compare-operations     Compare inputs, selected outputs and wire documents.
  --endpoint             HTTPS GraphQL endpoint. HTTP only on loopback.
  --token-env            Read a bearer token from this environment variable.
  --header-env           Add a header from an environment variable. Repeatable.
  --timeout-seconds      Total network timeout, 1 to 300 seconds (default 30).
  --add-cache-keys       Select missing type names and entity keys on the wire.
  --cache-key            Override an object key, e.g. Book=isbn,edition. Repeat per type.
  --audit-cache          Report missing cache selections and custom ID advice.
  --group-cache          Audit by type and field, with counts and examples.
  --cache-operations     Show total, missing and conflicting paths per key and operation.
  --all-errors           Collect the first failure in each operation (JSON v2).
  --operation-hashes     List SHA-256 digests of the exact generated requests.
  --cache-origins        Include source, inserted and disabled key counts by operation.
  --fail-on-disabled-cache-key
                         Exit 1 for opt-outs outside the reviewed list.
  --allow-disabled-cache-key Type
                         Allow this disabled object ID with the flag above. Repeatable.
  --fail-on-cache-risk   Run the cache audit and exit 1 if it finds any risks.
  --fail-on-cache-advice Exit 1 for unresolved custom ID advice.
  --fail-on-deprecated-cache-key
                         Exit 1 for active deprecated cache keys.
  --json                 Write a versioned validation report to stdout.
  --group-scalars        Audit and show counts and example paths per scalar.
  --audit-scalars        List nullable mapped inputs that accept a null encoder result.
  --fail-on-scalar-risk  Run the same audit and exit 1 if it finds any risks.
''';

const _schemaHeader =
    '# GENERATED CODE - DO NOT MODIFY BY HAND\n# Generated by Fetch Quest.';

void _warn(String message) => stderr.writeln('fetch_quest: warning: $message');

const _generatedHeader =
    '// GENERATED CODE - DO NOT MODIFY BY HAND\n// Generated by Fetch Quest.';

ArgParser _commandParser() => ArgParser()
  ..addOption('config', help: 'Fetch Quest manifest.')
  ..addFlag('add-cache-keys', negatable: false)
  ..addMultiOption('cache-key', splitCommas: false)
  ..addOption('schema', help: 'Local SDL or introspection JSON file.')
  ..addOption('scalars', help: 'Custom scalar mapping YAML file.')
  ..addFlag(
    'allow-deprecated-implementations',
    negatable: false,
    help: 'Allow implementations to deprecate active interface fields.',
  )
  ..addFlag('help', abbr: 'h', negatable: false);

final _name = RegExp(r'^[_a-zA-Z][_a-zA-Z0-9]*$');

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addCommand(
      'check-fixture',
      ArgParser()
        ..addOption('config')
        ..addOption('operation')
        ..addOption('input')
        ..addFlag('data-only', negatable: false)
        ..addFlag('check-wire-formats', negatable: false)
        ..addFlag('json', negatable: false)
        ..addFlag('help', abbr: 'h', negatable: false),
    )
    ..addCommand(
      'compare-operations',
      ArgParser()
        ..addFlag('compare-defaults', negatable: false)
        ..addFlag('compare-outputs', negatable: false)
        ..addFlag('github-actions', negatable: false)
        ..addFlag('json', negatable: false)
        ..addFlag('help', abbr: 'h', negatable: false),
    )
    ..addCommand(
      'check-cache',
      ArgParser()
        ..addMultiOption('expect-type', splitCommas: false)
        ..addFlag('json', negatable: false)
        ..addFlag('help', abbr: 'h', negatable: false),
    )
    ..addCommand('fetch-schema', fetchSchemaParser())
    ..addCommand(
      'generate',
      _commandParser()
        ..addOption('output', help: 'Generated Dart file.')
        ..addOption(
          'unknown-enums',
          allowed: UnknownEnumPolicy.values.map((policy) => policy.name),
          defaultsTo: UnknownEnumPolicy.reject.name,
          help: 'Handle new enum members in responses.',
        )
        ..addFlag(
          'check',
          negatable: false,
          help: 'Check output without writing.',
        ),
    )
    ..addCommand(
      'validate',
      _commandParser()
        ..addFlag('json', negatable: false)
        ..addFlag('group-scalars', negatable: false)
        ..addFlag('audit-scalars', negatable: false)
        ..addFlag('audit-cache', negatable: false)
        ..addFlag('group-cache', negatable: false)
        ..addFlag('cache-operations', negatable: false)
        ..addFlag('all-errors', negatable: false)
        ..addFlag('operation-hashes', negatable: false)
        ..addFlag('cache-origins', negatable: false)
        ..addFlag('fail-on-disabled-cache-key', negatable: false)
        ..addMultiOption('allow-disabled-cache-key', splitCommas: false)
        ..addFlag('fail-on-cache-advice', negatable: false)
        ..addFlag('fail-on-deprecated-cache-key', negatable: false)
        ..addFlag('fail-on-cache-risk', negatable: false)
        ..addFlag('fail-on-scalar-risk', negatable: false),
    )
    ..addCommand(
      'import-schema',
      ArgParser()
        ..addFlag('help', abbr: 'h', negatable: false)
        ..addOption('input', help: 'Local introspection JSON file.')
        ..addOption('output', help: 'Generated SDL file.')
        ..addFlag(
          'check',
          negatable: false,
          help: 'Check output without writing.',
        ),
    );

  late final ArgResults? command;
  FetchSchema? download;
  final cacheKeys = <String, List<String>>{};
  try {
    final results = parser.parse(arguments);
    command = results.command;
    if (results.flag('help') || (command != null && command.flag('help'))) {
      stdout.write(_usage);
      return;
    }
    if (command == null || results.rest.isNotEmpty) {
      throw const FormatException(
        'Choose generate, validate, check-cache, check-fixture, compare-operations, fetch-schema or import-schema.',
      );
    }
    if (command.name == 'validate') {
      final allow = command.multiOption('allow-disabled-cache-key');
      if (allow.isNotEmpty &&
          (!command.flag('fail-on-disabled-cache-key') ||
              allow.any((name) => !_name.hasMatch(name)))) {
        throw const FormatException(
          'Use --allow-disabled-cache-key with an object name and --fail-on-disabled-cache-key.',
        );
      }
    }
    if (command.name == 'check-fixture') {
      if (command.rest.isNotEmpty ||
          (command.option('config') ?? '').isEmpty ||
          (command.option('input') ?? '').isEmpty ||
          !_name.hasMatch(command.option('operation') ?? '')) {
        throw const FormatException(
          'Pass --config, --operation and --input to check-fixture.',
        );
      }
    } else if (command.name == 'compare-operations') {
      if (command.flag('github-actions') && command.flag('json')) {
        throw const FormatException(
          'Choose either --json or --github-actions.',
        );
      }
      if (command.rest.length != 2) {
        throw const FormatException(
          'Pass the previous and current manifests to compare-operations.',
        );
      }
    } else if (command.name == 'check-cache') {
      if (command
          .multiOption('expect-type')
          .any((type) => !_name.hasMatch(type))) {
        throw const FormatException(
          'Pass a GraphQL object name for each --expect-type.',
        );
      }
      if (command.rest.isEmpty) {
        throw const FormatException('Pass one or more Fetch Quest manifests.');
      }
    } else if (command.name == 'fetch-schema') {
      download = FetchSchema(command);
    } else if (command.name == 'import-schema') {
      if ((command.option('input') ?? '').isEmpty ||
          (command.option('output') ?? '').isEmpty ||
          command.rest.isNotEmpty) {
        throw const FormatException(
          'Pass --input and --output to import-schema.',
        );
      }
      if (command.option('output')!.toLowerCase().endsWith('.json')) {
        throw const FormatException(
          'Use an SDL output path such as schema.graphqls.',
        );
      }
    } else if (command.option('config') case final manifest?) {
      const allowed = {
        'config',
        'check',
        'json',
        'group-scalars',
        'audit-scalars',
        'audit-cache',
        'group-cache',
        'cache-operations',
        'all-errors',
        'operation-hashes',
        'cache-origins',
        'fail-on-disabled-cache-key',
        'allow-disabled-cache-key',
        'fail-on-cache-advice',
        'fail-on-deprecated-cache-key',
        'fail-on-cache-risk',
        'fail-on-scalar-risk',
      };
      if (manifest.isEmpty ||
          command.rest.isNotEmpty ||
          command.options.any(
            (name) => !allowed.contains(name) && command!.wasParsed(name),
          )) {
        throw const FormatException(
          'Use --config with a manifest path and no other inputs. '
          'Only generate --check and validate reporting flags may accompany it.',
        );
      }
    } else {
      if ((command.option('schema') ?? '').isEmpty) {
        throw const FormatException('Pass the schema file with --schema.');
      }
      if (command.rest.isEmpty) {
        throw const FormatException('Pass at least one operation file.');
      }
      if (command.option('scalars') == '') {
        throw const FormatException('Pass a YAML file with --scalars.');
      }
      for (final option in command.multiOption('cache-key')) {
        final pair = option.split('=');
        if (pair.length != 2 ||
            pair.first.isEmpty ||
            cacheKeys.containsKey(pair.first)) {
          throw const FormatException(
            'Use --cache-key Type=field,... once per object type.',
          );
        }
        cacheKeys[pair.first] = pair.last.isEmpty
            ? const []
            : pair.last.split(',');
      }
      if (command.name == 'generate' &&
          (command.option('output') ?? '').isEmpty) {
        throw const FormatException(
          'Pass the generated Dart file with --output.',
        );
      }
    }
  } on FormatException catch (error) {
    // Unknown options can include accidentally supplied credentials.
    final message =
        arguments.firstOrNull == 'fetch-schema' && error is ArgParserException
        ? 'Invalid fetch-schema arguments. Use environment variable names for authentication.'
        : error.message;
    stderr.writeln('fetch_quest: $message');
    stderr.write(_usage);
    exitCode = 64;
    return;
  }

  final report = command.name == 'validate'
      ? ValidationReport(command, _warn)
      : null;
  void fail(ValidationFailure error) {
    if (report != null && (report.json || report.collectErrors)) {
      // Parser and server messages may contain source text or literal values.
      report.writeFailure(error);
    } else {
      stderr.writeln('fetch_quest: ${error.message}');
    }
    exitCode = 1;
  }

  // The YAML parser can print source excerpts directly to stdout, including
  // values from a manifest or mapping. Keep JSON output a single safe object.
  final previousWarning = yamlWarningCallback;
  if (const {
    'check-cache',
    'check-fixture',
    'compare-operations',
  }.contains(command.name)) {
    final root = Directory.current.resolveSymbolicLinksSync();
    Future<FetchQuestProject> load(String manifest) =>
        _loadProject(manifest, root);
    yamlWarningCallback = (_, [_]) {};
    try {
      exitCode = command.name == 'check-cache'
          ? await checkCache(
              command.rest,
              load,
              json: command.flag('json'),
              expectedTypes: command.multiOption('expect-type'),
            )
          : await inspect(command, load);
    } finally {
      yamlWarningCallback = previousWarning;
    }
    return;
  }
  if (report?.json ?? false) yamlWarningCallback = (_, [_]) {};
  try {
    if (download != null) {
      await download.run(_warn);
    } else if (command.name == 'import-schema') {
      final path = command.option('input')!;
      _generate(command, command.option('output')!, [path], () {
        final snapshot = importIntrospection(
          File(path).readAsStringSync(),
          schemaName: path,
        );
        for (final warning in snapshot.warnings) {
          _warn('$path: $warning');
        }
        return '$_schemaHeader\n\n${snapshot.sdl}';
      });
    } else if (command.option('config') case final manifest?) {
      final root = Directory.current.resolveSymbolicLinksSync();
      final project = await _loadProject(manifest, root);
      if (report != null) {
        report.inputPaths = project.inputPaths;
        final summary = project.validate(
          onWarning: report.warning,
          onCacheKeyUsage: report.onCacheKeyUsage,
          onCacheKeyCoverage: report.onCacheKeyCoverage,
          onCacheKeyOrigin: report.onCacheKeyOrigin,
          onOperationDocument: report.onOperationDocument,
          onOperationError: report.onOperationError,
          onCacheRisk: report.onCacheRisk,
          onCacheKeyAdvice: report.onCacheKeyAdvice,
          onScalarRisk: report.audit(
            project.scalarMappingPath,
            project.scalarMappingLocation,
          ),
        );
        report.finish(summary);
      } else {
        final parent = File(project.outputPath).parent;
        if (!p.isWithin(
          root,
          p.join(
            await parent.resolveSymbolicLinks(),
            p.basename(project.outputPath),
          ),
        )) {
          throw FormatException(
            'Output is outside the package: ${project.outputPath}.',
          );
        }
        _generate(
          command,
          project.outputPath,
          project.inputPaths,
          () => project.generate(onWarning: _warn),
        );
      }
    } else {
      _run(command, report, cacheKeys);
    }
  } on ValidationFailure catch (error) {
    fail(error);
  } on FormatException catch (error) {
    fail(ValidationFailure(error.message, ValidationCode.invalidInput));
  } on FileSystemException catch (error) {
    fail(
      ValidationFailure(
        error.toString(),
        ValidationCode.inputError,
        file: error.path,
      ),
    );
  } finally {
    yamlWarningCallback = previousWarning;
  }
}

void _run(
  ArgResults command,
  ValidationReport? report,
  Map<String, List<String>> cacheKeys,
) {
  final schemaPath = p.normalize(command.option('schema')!);
  final schemaFile = File(schemaPath);
  final schema = schemaFile.readAsStringSync();
  final config = command.option('scalars');
  final scalars = config == null
      ? const <String, ScalarMapping>{}
      : parseScalarMappings(
          File(config).readAsStringSync(),
          sourceName: config,
        );
  final paths = command.rest.map(p.normalize).toSet().toList()..sort();
  final documents = <String, String>{
    for (final path in paths) path: File(path).readAsStringSync(),
  };
  final allowDeprecatedImplementations = command.flag(
    'allow-deprecated-implementations',
  );

  if (report != null) {
    report.inputPaths = [schemaPath];
    final summary = validateSources(
      schema: schema,
      documents: documents,
      schemaName: schemaPath,
      onWarning: report.warning,
      onCacheKeyUsage: report.onCacheKeyUsage,
      onCacheKeyCoverage: report.onCacheKeyCoverage,
      onCacheKeyOrigin: report.onCacheKeyOrigin,
      onOperationDocument: report.onOperationDocument,
      onOperationError: report.onOperationError,
      onCacheRisk: report.onCacheRisk,
      onCacheKeyAdvice: report.onCacheKeyAdvice,
      onScalarRisk: report.audit(config, scalars.scalarMappingLocation),
      scalars: scalars,
      allowDeprecatedImplementations: allowDeprecatedImplementations,
      addCacheKeys: command.flag('add-cache-keys'),
      cacheKeys: cacheKeys,
    );
    report.finish(summary);
    return;
  }

  final inputPaths = [schemaPath, ?config, ...paths];
  _generate(
    command,
    command.option('output')!,
    inputPaths,
    () => generateSources(
      schema: schema,
      documents: documents,
      schemaName: schemaPath,
      onWarning: _warn,
      scalars: scalars,
      allowDeprecatedImplementations: allowDeprecatedImplementations,
      addCacheKeys: command.flag('add-cache-keys'),
      cacheKeys: cacheKeys,
      unknownEnums: UnknownEnumPolicy.values.byName(
        command.option('unknown-enums')!,
      ),
    ),
  );
}

void _generate(
  ArgResults command,
  String path,
  List<String> inputs,
  String Function() generate,
) {
  final output = File(p.normalize(path));
  final inputPaths = [
    for (final file in inputs) File(file).resolveSymbolicLinksSync(),
  ];
  final header = command.name == 'import-schema'
      ? _schemaHeader
      : _generatedHeader;
  final current = _readOutput(output, inputPaths, header);
  final generated = generate();
  if (current == generated) {
    stdout.writeln('Generated output is up to date at ${output.path}.');
    return;
  }
  if (command.flag('check')) {
    final problem = current == null
        ? 'missing at ${output.path}'
        : 'stale at ${output.path} (${_difference(current, generated)})';
    throw FormatException(
      'Generated output is $problem. Run ${command.name} without --check.',
    );
  }
  _writeOutput(output, generated, inputPaths, header);
  stdout.writeln('Generated ${output.path}.');
}

// Describe the mismatch without printing operation text or allocating a list
// of lines for a potentially large generated library.
String _difference(String current, String expected) {
  if (current.contains('\r\n') &&
      current.replaceAll('\r\n', '\n') == expected) {
    return 'only line endings differ, expected LF';
  }
  var line = 1;
  for (var i = 0; i < current.length && i < expected.length; i++) {
    if (current.codeUnitAt(i) != expected.codeUnitAt(i)) break;
    if (current.codeUnitAt(i) == 10) line++;
  }
  return 'first difference on line $line';
}

String? _readOutput(File output, List<String> inputPaths, String header) {
  final type = FileSystemEntity.typeSync(output.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) {
    throw FormatException('Output must be a regular file: ${output.path}.');
  }
  final target = output.resolveSymbolicLinksSync();
  if (inputPaths.any(
    (input) => FileSystemEntity.identicalSync(input, target),
  )) {
    throw FormatException(
      'Output must differ from the input files: ${output.path}.',
    );
  }
  final bytes = output.readAsBytesSync();
  final current = utf8.decode(bytes);
  if (!current.startsWith('$header\n') &&
      !current.startsWith('${header.replaceAll('\n', '\r\n')}\r\n')) {
    throw FormatException(
      'Refusing to overwrite ${output.path}. Choose a new output path or move '
      'the existing file.',
    );
  }
  // The decoder strips a UTF-8 BOM. Keep it visible to the freshness check
  // so CLI and builder agree on the exact bytes.
  return switch (bytes) {
    [0xef, 0xbb, 0xbf, ...] => '\uFEFF$current',
    _ => current,
  };
}

void _writeOutput(
  File output,
  String generated,
  List<String> inputPaths,
  String header,
) {
  output.parent.createSync(recursive: true);
  final staging = output.parent.createTempSync('.fetch_quest-');
  try {
    final temporary = File(p.join(staging.path, 'output.dart'));
    temporary.writeAsStringSync(generated, flush: true);
    _readOutput(output, inputPaths, header);
    temporary.renameSync(output.path);
  } finally {
    staging.deleteSync(recursive: true);
  }
}

Future<FetchQuestProject> _loadProject(String manifest, String root) {
  final config = p.split(p.normalize(manifest)).join('/');
  Never invalidPath(String message) => throw ValidationFailure(
    message,
    ValidationCode.invalidConfig,
    file: config,
  );
  return FetchQuestProject.load(
    config,
    read: (path) async {
      final file = File(path);
      if (!p.isWithin(root, await file.resolveSymbolicLinks())) {
        invalidPath('Input is outside the package: $path.');
      }
      return file.readAsString();
    },
    // Local listing requires the platform context, including on Windows.
    find: (glob) => Glob(glob.pattern, caseSensitive: true)
        .list(followLinks: false)
        .where((file) => file is File)
        .map((file) {
          // A literal POSIX backslash would alias a Windows separator
          // when the project loader normalizes finder paths.
          if (!Platform.isWindows && file.path.contains('\\')) {
            invalidPath(
              'Rename the file containing a literal backslash: ${file.path}.',
            );
          }
          return p.split(p.relative(file.path)).join('/');
        }),
  );
}
