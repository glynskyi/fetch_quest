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

  test(
    'JSON hides schema paths on valid and strict metadata warnings',
    () async {
      final snapshot = File('example/lookup/schema.json').readAsStringSync();
      final schema = file('token=private-token.json')
        ..writeAsStringSync(snapshot.replaceFirst('"isOneOf": true,', ''));
      File('example/lookup/lookup.graphql').copySync(file('read.graphql').path);
      final args = ['--schema', schema.absolute.path, 'read.graphql'];
      final plain = await cli(dir, ['validate', '--cache-operations', ...args]);
      expect(plain.exitCode, 0);
      expect(plain.stderr, contains('isOneOf'));
      expect(plain.stderr, isNot(contains('private-token')));
      expect(plain.stderr, isNot(contains(dir.path)));
      final valid = await report(args);
      expect(valid['metadataWarnings'], [startsWith('schema: ')]);
      final strict = await report([
        ...args,
        '--group-cache',
        '--fail-on-cache-risk',
      ], 1);
      expect(strict['status'], 'cacheRisk');
      expect(strict['metadataWarnings'], valid['metadataWarnings']);
    },
  );

  test('advice quotes type names with special YAML meanings', () async {
    file('schema.graphql').writeAsStringSync(
      'scalar Serial type Query { book(tag: String): Null } type Null { id: Serial title: String }',
    );
    final result = await cli(dir, ['validate', ..._config, '--group-cache']);
    expect(result.exitCode, 0);
    expect(result.stderr, contains('cache_keys: {"Null": [id]}'));
    expect(result.stderr, contains('"Null": []'));
    file('api.fetch_quest.yaml').writeAsStringSync(
      '${_manifest}cache_keys: {"Null": [id]}\nadd_cache_keys: true\n',
    );
    final configured = await report([
      ..._config,
      '--group-cache',
      '--fail-on-cache-risk',
    ]);
    expect(
      (configured['cacheAudit'] as Map<String, Object?>)['adviceCount'],
      0,
    );
  });

  test(
    'custom ID advice stays visible after automatic keys without failing CI',
    () async {
      file('schema.graphql').writeAsStringSync(
        'scalar Barcode\n${_schema.replaceAll("id: ID!", "id: Barcode!")}',
      );
      final manifest = file('api.fetch_quest.yaml');
      const config = '${_manifest}add_cache_keys: true\n';
      manifest.writeAsStringSync(config);
      final direct = await report([
        ..._schemaArgs,
        '--add-cache-keys',
        '--audit-cache',
        file('read.graphql').absolute.path,
      ]);
      final strict = await report([..._config, '--fail-on-cache-risk']);
      expect(strict, direct);
      expect(strict['status'], 'valid');
      final details = strict['cacheAudit'] as Map<String, Object?>;
      expect(details['riskCount'], 0);
      expect(details['findings'], isEmpty);
      expect(details['adviceCount'], 1);
      expect((details['advice'] as List<Object?>).single, {
        'operation': 'Read',
        'path': 'Read.copy',
        'type': 'Book',
        'field': 'id',
        'scalar': 'Barcode',
        'deprecated': false,
        'schema': {'file': 'schema.graphql', 'line': 3, 'column': 13},
        'conflict': false,
        'file': 'read.graphql',
        'line': 2,
        'column': greaterThan(0),
      });
      final result = await cli(dir, ['validate', ..._config, '--audit-cache']);
      expect(result.exitCode, 0);
      expect(result.stdout, contains('0 risks, 1 custom ID to review'));
      expect(result.stderr, contains('cache_keys: {Book: [id]}'));
      expect(result.stderr, contains('Book: []'));
      expect(result.stderr, isNot(contains('private-token')));
      for (final fields in ['[id]', '[isbn, edition]', '[]']) {
        manifest.writeAsStringSync('${config}cache_keys: {Book: $fields}\n');
        final configured = await report([..._config, '--group-cache']);
        expect(configured['cacheAudit'], {
          'riskCount': 0,
          'adviceCount': 0,
          'groups': <Object?>[],
          'adviceGroups': <Object?>[],
        });
      }
    },
  );

  test(
    'grouped reports keep exact counts and a bounded conflict sample',
    () async {
      file('schema.graphql').writeAsStringSync(
        'scalar Barcode\n${_schema.replaceAll("id: ID!", "id: Barcode!")}',
      );
      file('read.graphql').writeAsStringSync('''
query Read {
  one: book(tag: "private-token") { title }
  two: book { title }
  three: book { title }
}
query Last { copy: book { id: title } }
''');
      final result = await report([
        ..._config,
        '--group-cache',
        '--fail-on-cache-risk',
      ], 1);
      expect(result['status'], 'cacheRisk');
      final audit = result['cacheAudit'] as Map<String, Object?>;
      expect(audit, isNot(contains('findings')));
      expect(audit, isNot(contains('advice')));
      expect(audit['riskCount'], 6);
      expect(audit['adviceCount'], 4);
      final groups = (audit['groups'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        groups.map((g) => (g['type'], g['field'], g['count'])),
        unorderedEquals([
          ('Query', '__typename', 2),
          ('Book', '__typename', 4),
        ]),
      );
      final advice =
          (audit['adviceGroups'] as List<Object?>).single
              as Map<String, Object?>;
      expect(advice['scalar'], 'Barcode');
      expect(advice['count'], 4);
      expect(advice['conflictCount'], 1);
      final examples = (advice['examples'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(examples, hasLength(3));
      final conflict = examples.singleWhere((e) => e['conflict'] == true);
      expect(conflict['file'], 'read.graphql');
      expect(conflict['path'], 'Last.copy');
      expect(conflict['line'], 6);
      expect(conflict['column'], greaterThan(0));
      final text = await cli(dir, [
        'validate',
        ..._config,
        '--group-cache',
        '--audit-cache',
      ]);
      expect(text.exitCode, 0);
      expect(
        text.stderr,
        contains('Book.id needs review at 4 paths, 1 conflict'),
      );
      expect(text.stderr, contains('read.graphql:6:'));
      expect(text.stderr, contains('Last.copy'));
      expect(text.stderr, isNot(contains('private-token')));
      final explicit = await report([
        ..._schemaArgs,
        '--group-cache',
        '--cache-key',
        'Book=id',
        'read.graphql',
      ]);
      final changed = explicit['cacheAudit'] as Map<String, Object?>;
      expect(changed['riskCount'], 10);
      expect(changed['adviceGroups'], isEmpty);
      final regular = (changed['groups'] as List<Object?>)
          .cast<Map<String, Object?>>();
      final ids = regular.singleWhere((g) => g['field'] == 'id');
      expect(ids['count'], 4);
      expect(ids['conflictCount'], 1);
      expect(ids['examples'], examples);
      file('read.graphql').writeAsStringSync('query Invalid { missing }');
      final invalid = await report([..._config, '--group-cache'], 1);
      expect(invalid['status'], 'invalid');
      expect(invalid['cacheAudit'], isNull);
    },
  );

  test(
    'advice gate is independent, with stable precedence and no reason leaks',
    () async {
      file('schema.graphql').writeAsStringSync('''
scalar Barcode
type Query { book(tag: String): Book }
type Book {
  id: Barcode! @deprecated(reason: "private-token")
  title: String!
}
''');
      const strict = [..._config, '--fail-on-cache-advice'];
      final result = await report(strict, 1);
      expect(result['status'], 'cacheAdvice');
      final details = result['cacheAudit'] as Map<String, Object?>;
      expect(details['riskCount'], 2);
      expect(details, isNot(contains('keys')));
      expect(details, isNot(contains('deprecatedKeys')));
      final item =
          (details['advice'] as List<Object?>).single as Map<String, Object?>;
      expect(item['deprecated'], true);
      expect(item['schema'], {
        'file': 'schema.graphql',
        'line': 4,
        'column': 3,
      });
      final both = await report([...strict, '--fail-on-cache-risk'], 1);
      expect(both['status'], 'cacheRisk');
      final args = [
        ..._schemaArgs,
        '--add-cache-keys',
        '--fail-on-cache-advice',
      ];
      final text = await cli(dir, ['validate', ...args, 'read.graphql']);
      expect(text.exitCode, 1);
      expect(text.stderr, contains('deprecated'));
      expect(text.stderr, contains('schema.graphql:4:3'));
      expect(text.stderr, isNot(contains('private-token')));
      expect(text.stderr, isNot(contains('Book: [id]')));
      final strictGrouped = await report([
        ...args,
        '--group-cache',
        'read.graphql',
      ], 1);
      final grouped = strictGrouped['cacheAudit'] as Map<String, Object?>;
      expect(grouped['riskCount'], 0);
      final group =
          (grouped['adviceGroups'] as List<Object?>).single
              as Map<String, Object?>;
      expect(group['schema'], item['schema']);
      expect(group['deprecated'], true);
      final configured = await report([
        ...args,
        '--cache-key',
        'Book=id',
        'read.graphql',
      ]);
      final keyed = configured['cacheAudit'] as Map<String, Object?>;
      expect(keyed['adviceCount'], 0);
      expect(keyed['deprecatedKeys'], [
        {
          'type': 'Book',
          'field': 'id',
          'policy': 'configured',
          'scalar': 'Barcode',
          'deprecated': true,
          'schema': item['schema'],
        },
      ]);
      final opted = await report([
        ...args,
        '--cache-key',
        'Book=',
        'read.graphql',
      ]);
      expect(opted['cacheAudit'], isNot(contains('deprecatedKeys')));
      file('schema.graphql').writeAsStringSync(_schema);
      final risksOnly = await report(strict);
      expect(risksOnly['status'], 'valid');
      expect((risksOnly['cacheAudit'] as Map<String, Object?>)['riskCount'], 3);
    },
  );

  test(
    'operation report counts paths once, keeps every reader, writer and stream',
    () async {
      file('schema.graphql').writeAsStringSync('''
scalar Barcode
type Query { book: Book }
type Mutation { edit: Book }
type Subscription { changed: Book }
type Book { id: Barcode isbn: String title: String }
''');
      file('read.graphql').writeAsStringSync('''
query Read { a: book { title } a: book { title } b: book { title } }
query Selected { book { id } }
query Again { book { title } }
mutation Write { edit { title } }
subscription Watch { changed { title } }
''');
      const args = [..._config, '--cache-operations', '--group-cache'];
      final text = await cli(dir, ['validate', ...args]);
      expect(text.exitCode, 0);
      expect(
        text.stderr,
        contains('query Read (2 paths, 2 missing, 0 conflicts)'),
      );
      expect(text.stderr, contains('mutation Write'));
      expect(text.stderr, contains('subscription Watch'));
      final result = await report(args);
      final audit = result['cacheAudit'] as Map<String, Object?>;
      expect(audit['adviceCount'], 5);
      final key =
          (audit['keys'] as List<Object?>).single as Map<String, Object?>;
      expect(key['policy'], 'candidate');
      expect(
        key['operations'],
        unorderedEquals([
          _operation('Read', 'query', 2, 2),
          _operation('Selected', 'query', 1, 0),
          _operation('Again', 'query', 1, 1),
          _operation('Write', 'mutation', 1, 1),
          _operation('Watch', 'subscription', 1, 1),
        ]),
      );
      for (final (policy, field, expected) in [
        ('[isbn]', 'isbn', 'configured'),
        ('[]', 'id', 'disabled'),
      ]) {
        file('api.fetch_quest.yaml').writeAsStringSync(
          '${_manifest}cache_keys: {Book: $policy}\nadd_cache_keys: true\n',
        );
        final configured = await report([
          ...args,
          '--fail-on-cache-risk',
          '--fail-on-cache-advice',
        ]);
        final keyed = configured['cacheAudit'] as Map<String, Object?>;
        final row =
            (keyed['keys'] as List<Object?>).single as Map<String, Object?>;
        expect(row['policy'], expected);
        expect(row['field'], field);
        expect(row['operations'], [
          for (final op
              in (key['operations'] as List<Object?>)
                  .cast<Map<String, Object?>>())
            {...op, 'missingCount': 0},
        ]);
      }
      file('read.graphql').writeAsStringSync('query Broken { missing }');
      final failure = await report(args, 1);
      expect(failure['status'], 'invalid');
      expect(failure['cacheAudit'], isNull);
      for (final flag in [
        '--cache-operations',
        '--fail-on-cache-advice',
        '--fail-on-deprecated-cache-key',
      ]) {
        expect((await cli(dir, ['generate', ..._config, flag])).exitCode, 64);
      }
    },
  );

  test(
    'coverage counts conflicts once across queried aliases, writes and streams',
    () async {
      file('schema.graphql').writeAsStringSync('''
scalar Serial
type Query { book: Book }
type Mutation { edit: Book }
type Subscription { changed: Book }
type Book { id: Serial title: String }
''');
      file('read.graphql').writeAsStringSync('''
query Read {
  one: book { id }
  two: book { title }
  three: book { id: title }
  one: book { title }
}
mutation Save { edit { id: title } }
subscription Watch { changed { id } }
''');
      for (final candidate in [true, false]) {
        final args = [
          ..._schemaArgs,
          '--cache-operations',
          if (!candidate) ...['--cache-key', 'Book=id'],
          'read.graphql',
        ];
        final result = await report(args);
        final audit = result['cacheAudit'] as Map<String, Object?>;
        final rows = (audit['keys'] as List<Object?>)
            .cast<Map<String, Object?>>();
        final operations = (rows.single['operations'] as List<Object?>)
            .cast<Map<String, Object?>>();
        final findings =
            (audit[candidate ? 'advice' : 'findings'] as List<Object?>)
                .cast<Map<String, Object?>>()
                .where((r) => r['field'] == 'id');
        expect(findings, hasLength(3));
        expect(
          operations,
          unorderedEquals([
            _operation('Read', 'query', 3, 2, 1),
            _operation('Save', 'mutation', 1, 1, 1),
            _operation('Watch', 'subscription', 1, 0),
          ]),
        );
        for (final op in operations) {
          final hits = findings.where((f) => f['operation'] == op['operation']);
          expect(op['missingCount'], hits.length);
          expect(
            op['conflictCount'],
            hits.where((f) => f['conflict'] == true).length,
          );
        }
        final grouped = await report(['--group-cache', ...args]);
        expect((grouped['cacheAudit'] as Map<String, Object?>)['keys'], rows);
        final text = await cli(dir, ['validate', ...args]);
        expect(text.stderr, contains('Read (3 paths, 2 missing, 1 conflict)'));
      }
    },
  );

  test(
    'deprecated gate only checks active policies and follows existing gates',
    () async {
      file('schema.graphql').writeAsStringSync('''
scalar Serial
type Query { product: Product copy: Copy }
type Product { id: ID @deprecated(reason: "private-token") uid: ID name: String }
type Copy { id: Serial @deprecated(reason: "private-token") title: String }
''');
      file('read.graphql')
          .writeAsStringSync('query Read { product { name } copy { title } }');
      const gate = '--fail-on-deprecated-cache-key';
      const args = [..._schemaArgs, gate];
      final plain = await report([..._config, '--audit-cache']);
      final strict = await report([..._config, gate], 1);
      expect(strict, {...plain, 'status': 'deprecatedCacheKey'});
      final audit = strict['cacheAudit'] as Map<String, Object?>;
      expect(audit, isNot(contains('keys')));
      expect(audit['deprecatedKeys'], [containsPair('type', 'Product')]);
      final text = await cli(dir, ['validate', ..._config, gate]);
      expect(text.exitCode, 1);
      expect(text.stderr, contains('Product.id is a deprecated cache key'));
      expect(text.stderr, isNot(contains('private-token')));
      expect(text.stdout, contains('1 deprecated key'));
      for (final (flags, status) in [
        (['--fail-on-cache-risk', '--fail-on-cache-advice'], 'cacheRisk'),
        (['--fail-on-cache-advice'], 'cacheAdvice'),
        (['--add-cache-keys', '--fail-on-cache-risk'], 'deprecatedCacheKey'),
      ]) {
        final checked = await report([
          ...args,
          '--group-cache',
          ...flags,
          'read.graphql',
        ], 1);
        expect(checked['status'], status);
        expect(
          (checked['cacheAudit'] as Map<String, Object?>)['deprecatedKeys'],
          hasLength(1),
        );
      }
      for (final override in [null, 'Copy=', 'Copy=id']) {
        final configured = override == 'Copy=id';
        final checked = await report([
          ...args,
          '--cache-key',
          'Product=uid',
          '--add-cache-keys',
          if (override != null) ...['--cache-key', override],
          'read.graphql',
        ], configured ? 1 : 0);
        expect(checked['status'], configured ? 'deprecatedCacheKey' : 'valid');
      }
      file('read.graphql').writeAsStringSync('query Invalid { missing }');
      final invalid = await report([..._config, gate], 1);
      expect(invalid['status'], 'invalid');
      expect(invalid, containsPair('cacheAudit', isNull));
    },
  );

  test(
    'interface key warnings and replacement coverage follow the wire',
    () async {
      for (final name in ['schema', 'catalog']) {
        File('example/cache_interface/$name.graphql')
            .copySync(file('$name.graphql').path);
      }
      const args = [
        ..._schemaArgs,
        '--cache-operations',
        '--fail-on-deprecated-cache-key',
      ];
      const replace = ['--cache-key', 'Book=uid', '--cache-key', 'Album=uid'];
      Future<Map<String, Object?>> audit(List<String> flags, int code) async {
        final result = await report([
          ...args,
          ...flags,
          'catalog.graphql',
        ], code);
        expect(result['status'], code == 1 ? 'deprecatedCacheKey' : 'valid');
        return result['cacheAudit'] as Map<String, Object?>;
      }

      final defaults = await audit(['--add-cache-keys'], 1);
      final deprecated = (defaults['deprecatedKeys'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        deprecated.map((row) => row['policy']),
        unorderedEquals(['default', 'shared']),
      );
      expect(defaults['riskCount'], 0);
      for (final auto in [false, true]) {
        final next = await audit([...replace, if (auto) '--add-cache-keys'], 0);
        expect(next, isNot(contains('deprecatedKeys')));
        final keys = (next['keys'] as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(keys, hasLength(2));
        for (final key in keys) {
          expect(key['field'], 'uid');
          expect(
            key['operations'],
            unorderedEquals([
              _operation('Browse', 'query', 2, auto ? 0 : 1),
              _operation('Rename', 'mutation', 1, auto ? 0 : 1),
            ]),
          );
        }
      }
      file('schema.graphql').writeAsStringSync('''
interface Product { id: ID @deprecated(reason: "private-token") name: String }
type Book implements Product { id: ID name: String }
type Query { product: Product }
''');
      file('catalog.graphql')
          .writeAsStringSync('query Read { product { id name } }');
      final shared = await audit([], 1);
      expect(shared['deprecatedKeys'], [containsPair('policy', 'shared')]);
      const disabled = ['--cache-key', 'Book='];
      final explicit = await audit(disabled, 1);
      expect(explicit['deprecatedKeys'], shared['deprecatedKeys']);
      file('catalog.graphql')
          .writeAsStringSync('query Read { product { name } }');
      expect(await audit(disabled, 0), isNot(contains('deprecatedKeys')));
    },
  );

  test(
    'deprecated default key reports safe converted SDL coordinates',
    () async {
      final snapshot = file('token=private-token.json')
        ..writeAsStringSync('''
{"__schema":{"queryType":{"name":"Query"},"directives":[],"types":[
 {"kind":"OBJECT","name":"Query","interfaces":[],"fields":[{"name":"book","args":[],"type":{"name":"Book"},"isDeprecated":false}]},
 {"kind":"OBJECT","name":"Book","interfaces":[],"fields":[
   {"name":"id","args":[],"type":{"name":"ID"},"isDeprecated":true,"deprecationReason":"private-token"},
   {"name":"title","args":[],"type":{"name":"String"},"isDeprecated":false}
 ]}
]}}
''');
      file('read.graphql').writeAsStringSync('query Read { book { title } }');
      final args = [
        '--schema',
        snapshot.absolute.path,
        '--add-cache-keys',
        '--cache-operations',
        'read.graphql',
      ];
      final result = await report(args);
      expect(await report(['--fail-on-deprecated-cache-key', ...args], 1), {
        ...result,
        'status': 'deprecatedCacheKey',
      });
      final audit = result['cacheAudit'] as Map<String, Object?>;
      final key =
          (audit['deprecatedKeys'] as List<Object?>).single
              as Map<String, Object?>;
      expect(key['policy'], 'default');
      expect(key['schema'], {
        'convertedSdl': true,
        'line': greaterThan(0),
        'column': greaterThan(0),
      });
      final text = await cli(dir, ['validate', ...args]);
      expect(text.stderr, contains('(converted SDL)'));
      expect(text.stderr, contains('deprecated cache key'));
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

Map<String, Object> _operation(
  String name,
  String kind,
  int count,
  int missing, [
  int conflicts = 0,
]) => {
  'operation': name,
  'kind': kind,
  'count': count,
  'missingCount': missing,
  'conflictCount': conflicts,
};
