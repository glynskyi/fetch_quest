import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _config = '''
scalars:
  Timestamp:
    type: DateTime
    typeImport: dart:core
    import: package:calendar/codecs.dart
    fromJsonFunctionName: readDate
    toJsonFunctionName: writeDate
''';

void main() {
  final cli = setUpCli();
  late Directory workspace;
  File file(String name) => File(p.join(workspace.path, name));

  Future<ProcessResult> run({bool validate = false, bool check = false}) =>
      cli(workspace, [
        validate ? 'validate' : 'generate',
        '--schema',
        'schema.graphql',
        '--scalars',
        'scalars.yaml',
        if (!validate) ...['--output', 'output.dart'],
        if (check) '--check',
        'query.graphql',
      ]);

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('fetch_quest_scalar_cli-');
    file('schema.graphql')
        .writeAsStringSync('scalar Timestamp type Query { now: Timestamp! }');
    file('query.graphql').writeAsStringSync('query Read { now }');
  });
  tearDown(() => workspace.deleteSync(recursive: true));

  test('CLI uses scalar mappings for generation and stale checks', () async {
    file('scalars.yaml').writeAsStringSync(_config);
    final result = await run();
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final generated = file('output.dart').readAsStringSync();
    expect(generated, contains("import 'package:calendar/codecs.dart'"));
    expect(generated, contains('.readDate'));
    file('scalars.yaml')
        .writeAsStringSync(_config.replaceAll('readDate', 'fromWire'));
    final check = await run(check: true);
    expect(check.exitCode, 1);
    expect(check.stderr, contains('stale at output.dart'));
    expect(check.stderr, contains('first difference on line'));
    expect(file('output.dart').readAsStringSync(), generated);
  });

  test('null rejection is a per-scalar opt-in with a boolean value', () {
    final entries = parseScalarMappings(
      '$_config    rejectNullEncoding: true\n'
      '  Other:\n'
      '    type: String\n'
      '    import: codecs.dart\n'
      '    fromJsonFunctionName: readText\n'
      '    toJsonFunctionName: writeText\n',
    );
    expect(entries['Timestamp']!.rejectNullEncoding, isTrue);
    expect(entries['Other']!.rejectNullEncoding, isFalse);
  });

  test(
    'changing only rejectNullEncoding invalidates nullable input output',
    () async {
      file('schema.graphql').writeAsStringSync(
        'scalar Timestamp type Query { next(after: Timestamp): String }',
      );
      file('query.graphql').writeAsStringSync(
        r'query Find($after: Timestamp) { next(after: $after) }',
      );
      final yaml = file('scalars.yaml');
      yaml.writeAsStringSync(_config);
      expect((await run()).exitCode, 0);
      final before = file('output.dart').readAsBytesSync();
      yaml.writeAsStringSync('$_config    rejectNullEncoding: false\n');
      expect((await run(check: true)).exitCode, 0);
      yaml.writeAsStringSync('$_config    rejectNullEncoding: true\n');
      expect((await run(validate: true)).exitCode, 0);
      expect((await run(check: true)).exitCode, 1);
      expect(file('output.dart').readAsBytesSync(), before);
      expect((await run()).exitCode, 0);
      expect(file('output.dart').readAsBytesSync(), isNot(before));
      expect((await run(check: true)).exitCode, 0);
    },
  );

  test('CLI rejects invalid YAML and mapping properties', () async {
    for (final (source, diagnostic) in [
      ('scalars: [', 'scalars.yaml'),
      for (final value in ['"true"', 'null', '0', '[]'])
        (
          '$_config    rejectNullEncoding: $value\n',
          'scalars.Timestamp.rejectNullEncoding',
        ),
      ('scalars: {Timestamp: {type: DateTime}}', 'scalars.Timestamp.import'),
      (_config.replaceFirst('typeImport:', 'wrong:'), 'wrong'),
      (_config.replaceFirst('Timestamp:', 'Query:'), 'Query'),
    ]) {
      file('scalars.yaml').writeAsStringSync(source);
      final result = await run(validate: true);
      expect(result.exitCode, 1, reason: '${result.stderr}');
      expect(result.stderr, contains(diagnostic));
      expect(result.stderr, isNot(contains('Unhandled exception')));
    }
  });

  test('human diagnostics locate settings without echoing codecs', () async {
    file('scalars.yaml')
        .writeAsStringSync(_config.replaceFirst('writeDate', 'private(value)'));
    for (final validate in [true, false]) {
      final result = await run(validate: validate);
      expect(result.exitCode, 1);
      expect(result.stdout, isEmpty);
      expect(
        (result.stderr as String).trim(),
        'fetch_quest: scalars.yaml:7:5: Invalid toJsonFunctionName for scalar "Timestamp".',
      );
    }
    expect(file('output.dart').existsSync(), isFalse);
  });

  test('a copied mapping keeps its key location until renamed', () {
    final mapping = parseScalarMappings(_config, sourceName: 'lib/dates.yaml');
    void check(Map<String, ScalarMapping> scalars, String diagnostic) {
      expect(
        () => validate(
          schema: 'type Query { now: String }',
          document: 'query Read { now }',
          scalars: scalars,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            diagnostic,
          ),
        ),
      );
    }

    check(
      {...mapping},
      'lib/dates.yaml:2:3: Expected a custom scalar declaration for "Timestamp".',
    );
    const instant = ScalarMapping(
      type: 'DateTime',
      import: 'codecs.dart',
      fromJsonFunctionName: 'readDate',
      toJsonFunctionName: 'writeDate',
    );
    for (final value in [mapping['Timestamp']!, instant]) {
      check({
        'Instant': value,
      }, 'schema.graphql: Expected a custom scalar declaration for "Instant".');
    }
  });
}
