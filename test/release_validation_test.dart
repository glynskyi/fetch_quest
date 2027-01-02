import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../example/books.g.dart' as books;
import '../example/compare_operations.dart' show compareOperations;
import 'support/cli.dart';

void main() {
  final cli = setUpCli();
  late Directory root;

  void put(String name, String content) {
    File(p.join(root.path, name)).writeAsStringSync(content);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('fq-check-');
    addTearDown(() => root.deleteSync(recursive: true));
    put('schema.graphql', '''
      type Query { book(id: ID!): Book }
      type Book { id: ID! title: String }
    ''');
    put('api.fetch_quest.yaml', '''
schema: schema.graphql
operations: [read.graphql]
''');
  });

  Future<Map<String, dynamic>> check(
    List<String> options, {
    int code = 0,
    bool direct = false,
  }) async {
    final result = await cli(root, [
      'validate',
      '--json',
      ...options,
      if (direct) ...[
        '--schema',
        'schema.graphql',
        'read.graphql',
      ] else ...[
        '--config',
        'api.fetch_quest.yaml',
      ],
    ]);
    expect(result.exitCode, code, reason: '${result.stdout} ${result.stderr}');
    expect(result.stderr, isEmpty);
    expect(result.stdout, isNot(contains('private-value')));
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  }

  test(
    'independent errors carry operation names without partial audits',
    () async {
      put('read.graphql', '''
query First { book { title } }
query Valid { book(id: "42") { title } }
query Second { book(id: "private-value") { missing } }
''');
      final first = await check([], code: 1);
      expect(first['version'], 1);
      expect(first, isNot(contains('errors')));
      for (final direct in [true, false]) {
        final result = await check(
          ['--all-errors', '--cache-origins', '--operation-hashes'],
          code: 1,
          direct: direct,
        );
        expect(result['version'], 2);
        expect(result['errors'], [
          {'operation': 'First', ...first['error'] as Map},
          {
            'operation': 'Second',
            'code': 'graphqlValidation',
            'file': 'read.graphql',
            'line': 3,
            'column': 44,
          },
        ]);
        for (final key in ['summary', 'cacheAudit', 'operationHashes']) {
          expect(result[key], isNull);
        }
      }
      put('read.graphql', 'query Read { book(id: "42") { title } }');
      final success = await check(['--all-errors']);
      expect(success['errors'], isEmpty);
      expect(success['status'], 'valid');
      put('read.graphql', 'query Broken {');
      final broken = await check(['--all-errors'], code: 1);
      expect(broken['errors'], hasLength(1));
      expect(broken['errors'][0]['code'], 'graphqlSyntax');
    },
  );

  test(
    'origin counts distinguish selections, opt-outs and shared insertions',
    () async {
      put('read.graphql', '''
query Read {
  one: book(id: "private-value") { id }
  two: book(id: "42") { title }
}
''');
      final before = await check(['--cache-origins', '--operation-hashes']);
      final after = await check([
        '--cache-origins',
        '--operation-hashes',
        '--add-cache-keys',
      ], direct: true);
      dynamic op(Map<String, dynamic> report) =>
          report['cacheAudit']['keys'].single['operations'].single;
      expect(compareOperations(before, before), isEmpty);
      expect(compareOperations(before, after), ['document Read', 'cache Read']);
      expect(
        () => compareOperations(before, {'version': 1}),
        throwsFormatException,
      );
      expect(op(before)['selectedCount'], 1);
      expect(op(before)['insertedCount'], 0);
      expect(op(before)['missingCount'], 1);
      expect(op(after)['selectedCount'], 1);
      expect(op(after)['insertedCount'], 1);
      expect(op(after)['missingCount'], 0);
      expect(
        after['operationHashes']['Read'],
        isNot(before['operationHashes']['Read']),
      );
      const disabled = ['--cache-key', 'Book=', '--fail-on-disabled-cache-key'];
      final failure = await check(disabled, code: 1, direct: true);
      expect(failure['status'], 'disabledCacheKey');
      expect(failure['cacheAudit']['disabledCount'], 2);
      expect(failure['cacheAudit']['unreviewedTypes'], ['Book']);
      expect(op(failure)['disabledCount'], 2);
      expect(op(failure)['selectedCount'], 0);
      final allowed = await check([
        ...disabled,
        '--allow-disabled-cache-key',
        'Book',
      ], direct: true);
      expect(allowed['cacheAudit']['unreviewedTypes'], isEmpty);
      expect(allowed['status'], 'valid');
      expect(
        (await cli(root, [
          'validate',
          '--allow-disabled-cache-key',
          'Book',
          '--config',
          'api.fetch_quest.yaml',
        ])).exitCode,
        64,
      );
      put('schema.graphql', '''
interface Node { id: ID! @deprecated }
type Book implements Node { id: ID! title: String }
type Query { book(id: ID!): Node }
''');
      put('read.graphql', 'query Shared { book(id:"42") { __typename } }');
      final shared = await check([
        '--cache-origins',
        '--add-cache-keys',
      ], direct: true);
      final keys = shared['cacheAudit']['keys'] as List;
      expect(keys, hasLength(2));
      for (final key in keys) {
        expect(key['operations'].single['insertedCount'], 1);
      }
    },
  );

  test(
    'hashes match actual generated requests including reachable fragments',
    () async {
      put('schema.graphql', File('example/schema.graphql').readAsStringSync());
      put('read.graphql', File('example/books.graphql').readAsStringSync());
      final report = await check(['--operation-hashes']);
      final digest = sha256.convert(
        utf8.encode(const books.GetBook(id: '42').document),
      );
      expect(report['operationHashes']['GetBook'], digest.toString());
      expect(report['operationHashes'], hasLength(2));
      expect(await check([]), isNot(contains('operationHashes')));
    },
  );

  test('one broken fragment identifies each affected operation and no unaffected one', () {
    final affected = <String>[];
    expect(
      () => validate(
        schema: 'type Query { title: String }',
        document: '''
        fragment Text on Query { oldTitle }
        query Read { ...Text }
        query Safe { title }
        query Preview { ...Text }
      ''',
        onOperationError: (name, _) => affected.add(name),
        onOperationDocument: (_, _) => fail('partial hash'),
        onCacheKeyOrigin: (_, _) => fail('partial origin'),
      ),
      throwsFormatException,
    );
    expect(affected, ['Read', 'Preview']);
  });
  test(
    'guarded inputs, partial coverage and disabled keys remain independent',
    () async {
      put('schema.graphql', '''
scalar Stamp
type Query { shelf(at: Stamp): [Item!]! }
type Book { id: ID! @deprecated name: String }
type Preview { id: ID! label: String }
union Item = Book | Preview
''');
      put('read.graphql', r'''
query Shelf($at: Stamp) {
  one: shelf(at: $at) { ... on Book { id name } ... on Preview { label } }
  two: shelf { ... on Book { name } ... on Preview { label } }
}
''');
      const mapping = '''
scalars:
  Stamp:
    type: DateTime
    import: package:app/codecs.dart
    fromJsonFunctionName: readStamp
    toJsonFunctionName: writeStamp
''';
      const gates = [
        '--scalars',
        'scalars.yaml',
        '--fail-on-scalar-risk',
        '--cache-key',
        'Preview=',
        '--fail-on-cache-risk',
        '--fail-on-deprecated-cache-key',
        '--fail-on-disabled-cache-key',
        '--operation-hashes',
        '--all-errors',
      ];
      put('scalars.yaml', mapping);
      final unsafe = await check(gates, direct: true, code: 1);
      expect(unsafe['status'], 'scalarRisk');
      expect(unsafe['cacheAudit']['unreviewedTypes'], ['Preview']);
      put('scalars.yaml', '$mapping    rejectNullEncoding: true\n');
      final guarded = await check(gates, direct: true, code: 1);
      expect(guarded['status'], 'cacheRisk');
      expect(guarded['scalarAudit']['riskCount'], 0);
      expect(guarded['errors'], isEmpty);
      final books = (guarded['cacheAudit']['keys'] as List).singleWhere(
        (key) => key['type'] == 'Book',
      );
      expect(books['operations'].single['missingCount'], 1);
      expect(books['operations'].single['selectedCount'], 1);
      expect(books['deprecated'], isTrue);
      final added = await check(
        [...gates, '--add-cache-keys'],
        direct: true,
        code: 1,
      );
      expect(added['status'], 'deprecatedCacheKey');
      expect(added['cacheAudit']['riskCount'], 0);
      expect(added['cacheAudit']['disabledCount'], 2);
      expect(added['operationHashes'], isNot(guarded['operationHashes']));

      // Reviewing one embedded union member must not suppress the other.
      final partial = await check(
        [
          ...gates,
          '--add-cache-keys',
          '--cache-key',
          'Book=',
          '--allow-disabled-cache-key',
          'Preview',
        ],
        direct: true,
        code: 1,
      );
      expect(partial['status'], 'disabledCacheKey');
      expect(partial['cacheAudit']['unreviewedTypes'], ['Book']);
      final reviewed = await check([
        ...gates,
        '--add-cache-keys',
        '--cache-key',
        'Book=',
        '--allow-disabled-cache-key',
        'Preview',
        '--allow-disabled-cache-key',
        'Book',
      ], direct: true);
      expect(reviewed['operationHashes'], partial['operationHashes']);
      expect(reviewed['operationHashes'], isNot(added['operationHashes']));
    },
  );
}
