import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _schema = '''
type Query { book(tag: String): Book! }
type Book { id: ID! isbn: String! edition: Int! title: String! }
''';
const _query = '''
query Read {
  copy: book(tag: "private-token") { title }
}
''';
const _manifest = '''
schema: schema.graphql
operations: [read.graphql]
''';
const _config = ['--config', 'api.fetch_quest.yaml'];
const _schemaArgs = ['--schema', 'schema.graphql'];

void main() {
  final cli = setUpCli();
  late Directory dir;
  File file(String name) => File(p.join(dir.path, name));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fetch_quest_cache_cli-');
    addTearDown(() => dir.deleteSync(recursive: true));
    file('schema.graphql').writeAsStringSync(_schema);
    file('read.graphql').writeAsStringSync(_query);
    file('api.fetch_quest.yaml').writeAsStringSync(_manifest);
  });

  Future<Map<String, Object?>> report(
    List<String> flags, [
    int code = 0,
  ]) async {
    final result = await cli(dir, ['validate', '--json', ...flags]);
    expect(result.exitCode, code, reason: '${result.stdout} ${result.stderr}');
    expect(result.stderr, isEmpty);
    final text = result.stdout as String;
    expect(text, isNot(contains('private-token')));
    expect(text, isNot(contains(dir.path)));
    return jsonDecode(text) as Map<String, Object?>;
  }

  test(
    'advisory and strict cache audits have stable sanitized findings',
    () async {
      expect(await report(_config), isNot(contains('cacheAudit')));
      final audit = await report([..._config, '--audit-cache']);
      expect(audit['status'], 'valid');
      final strict = await report([
        ..._schemaArgs,
        '--fail-on-cache-risk',
        file('read.graphql').absolute.path,
      ], 1);
      expect(strict, {...audit, 'status': 'cacheRisk'});
      final details = strict['cacheAudit'] as Map<String, Object?>;
      expect(details['riskCount'], 3);
      final findings = (details['findings'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        findings.map((row) => (row['path'], row['type'], row['field'])),
        unorderedEquals([
          ('Read', 'Query', '__typename'),
          ('Read.copy', 'Book', 'id'),
          ('Read.copy', 'Book', '__typename'),
        ]),
      );
      for (final row in findings) {
        expect(row['operation'], 'Read');
        expect(row['file'], 'read.graphql');
        expect(row['line'], greaterThan(0));
        expect(row['column'], greaterThan(0));
        expect(row['conflict'], false);
      }
      final text = await cli(dir, [
        'validate',
        ..._config,
        '--fail-on-cache-risk',
      ]);
      expect(text.exitCode, 1);
      expect(text.stderr, contains('Read.copy (Book) needs id'));
      expect(text.stderr, isNot(contains('private-token')));
      expect(text.stdout, contains('Cache audit: 3 risks.'));
    },
  );

  test('manifest and direct generation add the same composite key, with freshness checks', () async {
    const direct = [
      'generate',
      ..._schemaArgs,
      '--output',
      'direct.dart',
      '--add-cache-keys',
      '--cache-key',
      'Book=isbn,edition',
      'read.graphql',
    ];
    final generated = await cli(dir, direct);
    expect(generated.exitCode, 0, reason: '${generated.stderr}');
    final manifest = file('api.fetch_quest.yaml');
    manifest.writeAsStringSync(
      '${_manifest}cache_keys: {Book: [isbn, edition]}\nadd_cache_keys: true\n',
    );
    expect((await cli(dir, ['generate', ..._config])).exitCode, 0);
    final output = file('api.fetch_quest.dart');
    final source = output.readAsStringSync();
    expect(source, file('direct.dart').readAsStringSync());
    expect(
      source,
      generate(
        schema: _schema,
        document: _query,
        addCacheKeys: true,
        cacheKeys: const {
          'Book': ['isbn', 'edition'],
        },
      ),
    );
    expect(source, contains('isbn'));
    expect(source, contains('edition'));
    expect(source, isNot(contains('final String isbn')));
    expect((await report([..._config, '--fail-on-cache-risk']))['cacheAudit'], {
      'riskCount': 0,
      'findings': <Object?>[],
    });
    expect((await cli(dir, ['generate', ..._config, '--check'])).exitCode, 0);
    manifest.writeAsStringSync(_manifest);
    final stale = await cli(dir, ['generate', ..._config, '--check']);
    expect(stale.exitCode, 1);
    expect(stale.stderr, contains('stale'));
    expect(output.readAsStringSync(), source);
  });

  test('key-only overrides are advisory until generation is enabled', () async {
    file('api.fetch_quest.yaml')
        .writeAsStringSync('${_manifest}cache_keys: {Book: []}\n');
    final fromManifest = await report([..._config, '--audit-cache']);
    final direct = await report([
      ..._schemaArgs,
      '--audit-cache',
      '--cache-key',
      'Book=',
      'read.graphql',
    ]);
    expect(fromManifest, direct);
    expect((direct['cacheAudit'] as Map<String, Object?>)['riskCount'], 2);
    expect((await cli(dir, ['generate', ..._config])).exitCode, 0);
    expect(
      file('api.fetch_quest.dart').readAsStringSync(),
      generate(schema: _schema, document: _query),
    );
  });

  test(
    'invalid options fail without changing input or leaking private values',
    () async {
      for (final option in [
        'add_cache_keys: 1',
        'cache_keys: null',
        'cache_keys: [Book]',
        'cache_keys: {Book: isbn}',
        'cache_keys: {Book: [1]}',
        'cache_keys: {Book: [private-token]}',
        'cache_keys: {Book: [id,id]}',
      ]) {
        file('api.fetch_quest.yaml').writeAsStringSync('$_manifest$option\n');
        final invalid = await report([..._config, '--audit-cache'], 1);
        expect(invalid['status'], 'invalid', reason: option);
        expect(invalid['cacheAudit'], isNull);
        expect(invalid['summary'], isNull);
      }
      for (final args in [
        [..._config, '--add-cache-keys'],
        [..._config, '--cache-key', 'Book=id'],
        [..._schemaArgs, '--cache-key', 'Book', 'read.graphql'],
        [
          ..._schemaArgs,
          '--cache-key',
          'Book=isbn',
          '--cache-key',
          'Book=id',
          'read.graphql',
        ],
      ]) {
        expect((await cli(dir, ['validate', ...args])).exitCode, 64);
      }
      expect(file('read.graphql').readAsStringSync(), _query);
    },
  );

  test(
    'alias collision is actionable, automatic addition fails safely',
    () async {
      file('read.graphql')
          .writeAsStringSync('query Read { book { id: title } }');
      final result = await report([..._config, '--audit-cache']);
      final audit = result['cacheAudit'] as Map<String, Object?>;
      final rows = (audit['findings'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(rows.singleWhere((r) => r['field'] == 'id')['conflict'], true);
      final error = await report([
        ..._schemaArgs,
        '--add-cache-keys',
        '--audit-cache',
        'read.graphql',
      ], 1);
      expect(error['status'], 'invalid');
      expect(error['cacheAudit'], isNull);
    },
  );

  test(
    'reports both scalar and cache gates without changing default JSON',
    () async {
      file('schema.graphql').writeAsStringSync(
        'scalar Stamp type Query { book(at: Stamp): Book } type Book { id: ID title: String }',
      );
      file('read.graphql').writeAsStringSync(
        r'query Read($at: Stamp) { book(at: $at) { title } }',
      );
      file('scalars.yaml').writeAsStringSync('''
scalars:
  Stamp:
    type: DateTime
    import: package:app/codecs.dart
    fromJsonFunctionName: readStamp
    toJsonFunctionName: writeStamp
''');
      const inputs = [
        ..._schemaArgs,
        '--scalars',
        'scalars.yaml',
        '--fail-on-scalar-risk',
        '--group-scalars',
      ];
      final scalar = await report([...inputs, 'read.graphql'], 1);
      final both = await report([
        ...inputs,
        '--fail-on-cache-risk',
        'read.graphql',
      ], 1);
      expect(both['status'], 'scalarRisk');
      expect(both['scalarAudit'], scalar['scalarAudit']);
      expect((both['cacheAudit'] as Map<String, Object?>)['riskCount'], 3);
      final added = await report([
        ...inputs,
        '--fail-on-cache-risk',
        '--add-cache-keys',
        'read.graphql',
      ], 1);
      expect(added['status'], 'scalarRisk');
      expect((added['cacheAudit'] as Map<String, Object?>)['riskCount'], 0);
    },
  );
}
