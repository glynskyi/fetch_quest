import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

void main() {
  final cli = setUpCli();
  late Directory dir;
  File file(String name) => File(p.join(dir.path, name));
  const convert = [
    'import-schema',
    '--input',
    'schema.json',
    '--output',
    'snapshot.graphqls',
  ];
  const manifest = ['--config', 'api.fetch_quest.yaml'];
  setUp(() {
    dir = Directory.systemTemp.createTempSync('fetch_quest_snapshot_');
    for (final name in ['schema.json', 'lookup.graphql']) {
      File('example/lookup/$name').copySync(file(name).path);
    }
    file(
      'api.fetch_quest.yaml',
    ).writeAsStringSync('schema: schema.json\noperations: [lookup.graphql]\n');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'a JSON snapshot with an SDL filename explains how to import it',
    () async {
      file('schema.json').copySync(file('unknown.graphql').path);
      final result = await cli(dir, [
        'validate',
        '--schema',
        'unknown.graphql',
        'lookup.graphql',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('.json schema path'));
    },
  );

  test('JSON, imported SDL and YAML generate the same typed choice', () async {
    Future<void> run(List<String> args) async {
      final result = await cli(dir, args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, isEmpty);
    }

    await run(convert);
    await run([...convert, '--check']);
    expect(
      file('snapshot.graphqls').readAsStringSync(),
      contains('input BookKey @oneOf'),
    );
    await run(['validate', ...manifest]);
    await run(['generate', ...manifest]);
    const output = 'api.fetch_quest.dart';
    expect(
      file(output).readAsStringSync(),
      File('example/lookup/lookup.g.dart').readAsStringSync(),
    );
    for (final schema in ['schema.json', 'snapshot.graphqls']) {
      await run(['validate', '--schema', schema, 'lookup.graphql']);
      await run([
        'generate',
        '--schema',
        schema,
        '--output',
        output,
        '--check',
        'lookup.graphql',
      ]);
    }
  });

  test('a missing OneOf flag is reported in all workflows', () async {
    final json = file('schema.json');
    json.writeAsStringSync(
      json.readAsStringSync().replaceFirst('"isOneOf": true,', ''),
    );
    for (final args in [
      convert,
      ['validate', '--schema', 'schema.json', 'lookup.graphql'],
      ['generate', ...manifest],
    ]) {
      final result = await cli(dir, args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, contains('schema.json'));
      expect(result.stderr, contains('isOneOf'));
    }
  });

  test('conversion preserves stale, handwritten and invalid inputs', () async {
    final output = file('snapshot.graphqls');
    expect((await cli(dir, [...convert, '--check'])).exitCode, 1);
    expect(output.existsSync(), isFalse);
    expect((await cli(dir, convert)).exitCode, 0);
    output.writeAsStringSync('extra', mode: FileMode.append);
    final stale = await cli(dir, [...convert, '--check']);
    expect(stale.exitCode, 1);
    expect(stale.stderr, contains('import-schema without --check'));
    expect(output.readAsStringSync(), endsWith('extra'));
    final json = file('schema.json');
    json.writeAsStringSync('{"errors":[{"message":"Unavailable"}]}');
    final invalid = await cli(dir, convert);
    expect(invalid.exitCode, 1);
    expect(invalid.stderr, contains('Unavailable'));
    expect(output.readAsStringSync(), endsWith('extra'));
    output.writeAsStringSync('type Query { local: Int }');
    final conflict = await cli(dir, convert);
    expect(conflict.stderr, contains('Refusing to overwrite'));
    expect(output.readAsStringSync(), startsWith('type Query'));
    expect(
      (await cli(dir, ['import-schema', '--input', 'schema.json'])).exitCode,
      64,
    );
    expect((await cli(dir, [...convert.take(4), 'schema.json'])).exitCode, 64);
    expect(json.readAsStringSync(), contains('Unavailable'));
  });
}
