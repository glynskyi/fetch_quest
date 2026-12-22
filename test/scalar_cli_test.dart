import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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
  late Directory workspace;
  File file(String name) => File(p.join(workspace.path, name));

  Future<ProcessResult> run({bool validate = false, bool check = false}) =>
      Process.run(Platform.resolvedExecutable, [
        '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
        p.absolute('bin', 'fetch_quest.dart'),
        validate ? 'validate' : 'generate',
        '--schema',
        'schema.graphql',
        '--scalars',
        'scalars.yaml',
        if (!validate) ...['--output', 'output.dart'],
        if (check) '--check',
        'query.graphql',
      ], workingDirectory: workspace.path);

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
    expect(check.stderr, contains('missing or stale'));
    expect(file('output.dart').readAsStringSync(), generated);
  });

  test('CLI rejects invalid YAML and mapping properties', () async {
    for (final (source, diagnostic) in [
      ('scalars: [', 'scalars.yaml'),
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
}
