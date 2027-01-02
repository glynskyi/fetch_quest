import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _schema = '''
type Query { book(tag: String): Book! search: [Hit!]! }
type Mutation { save: Book! saveHit: Hit! }
type Subscription { changed: Book! }
type Book { id: ID! title: String! isbn: String! year: Int! }
type Author { id: ID! name: String! }
union Hit = Book | Author
''';

const _reader =
    'query Read { copy: book(tag: "literal-secret") { __typename id title } }';
const _writer = 'mutation Save { save { title } }';

void main() {
  final cli = setUpCli();
  late Directory dir;
  File file(String name) => File(p.join(dir.path, name));
  void project(
    String name,
    String query, {
    String keys = '{}',
    bool add = true,
  }) {
    file('$name.graphql').writeAsStringSync(query);
    file('$name.fetch_quest.yaml').writeAsStringSync('''
schema: schema.graphql
operations: [$name.graphql]
add_cache_keys: $add
cache_keys: $keys
''');
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fq_consistency_');
    addTearDown(() => dir.deleteSync(recursive: true));
    file('schema.graphql').writeAsStringSync(_schema);
    project('read', _reader, add: false);
    project('write', _writer);
  });

  Future<Map<String, dynamic>> check(
    int status, [
    List<String> names = const ['read', 'write'],
  ]) async {
    final result = await cli(dir, [
      'check-cache',
      '--json',
      for (final name in names) '$name.fetch_quest.yaml',
    ]);
    expect(
      result.exitCode,
      status,
      reason: '${result.stdout} ${result.stderr}',
    );
    expect(result.stderr, isEmpty);
    expect(result.stdout, isNot(contains('literal-secret')));
    expect(file('read.fetch_quest.dart').existsSync(), isFalse);
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  }

  test(
    'selected and inserted are equivalent, also for reordered composite keys',
    () async {
      expect(await check(0), {
        'version': 1,
        'ok': true,
        'comparedTypes': 1,
        'comparedTypeNames': ['Book'],
        'missingExpectedTypes': <String>[],
        'issues': <Object>[],
      });
      project('read', _reader, keys: '{Book: [year, isbn]}');
      project('write', _writer, keys: '{Book: [isbn, year]}');
      expect((await check(0))['comparedTypes'], 1);
      expect((await check(0, ['read']))['comparedTypes'], 0);
    },
  );

  test('separately valid manifests disagree about one composite key', () async {
    project('write', _writer, keys: '{Book: [id, year]}');
    final report = await check(1);
    expect(report['issues'], [containsPair('differentKeys', true)]);
    final text = await cli(dir, [
      'check-cache',
      'read.fetch_quest.yaml',
      'write.fetch_quest.yaml',
    ]);
    expect(text.exitCode, 1);
    expect(text.stderr, contains('#1 query Read.copy'));
    expect(text.stderr, contains('#2 mutation Save.save'));
    expect(text.stderr, isNot(contains('literal-secret')));
  });

  test('compares paths within a single manifest and flags partial subscription coverage', () async {
    project('both', r'''
      query Read { a: book { __typename id } b: book { __typename id } }
      subscription Watch($show: Boolean!) { updates: changed { id @include(if: $show) } }
    ''', add: false);
    final report = await check(1, ['both']);
    final issue = (report['issues'] as List).single as Map;
    expect(issue['differentKeys'], isFalse);
    expect(issue['incomplete'], isTrue);
    expect(
      (issue['selections'] as List).last,
      allOf(
        containsPair('path', 'Watch.updates'),
        containsPair('missing', ['__typename', 'id']),
      ),
    );
  });

  test('flags conflicting aliases and unconfigured custom IDs', () async {
    file('schema.graphql').writeAsStringSync(
      'scalar UUID\n${_schema.replaceAll("id: ID!", "id: UUID!")}',
    );
    project(
      'write',
      'mutation Save { save { __typename id: title } }',
      add: false,
    );
    final issue = ((await check(1))['issues'] as List).single as Map;
    expect(
      (issue['selections'] as List).last,
      containsPair('conflicts', ['id']),
    );
  });

  test('compares concrete union members, including opt-outs', () async {
    const read = 'query Search { search { __typename } }';
    const write = 'mutation Save { saveHit { __typename } }';
    project('read', read, keys: '{Book: []}');
    project('write', write, keys: '{Book: [], Author: []}');
    expect((await check(1))['issues'], [containsPair('type', 'Author')]);
    project('read', read, keys: '{Book: [], Author: []}');
    expect((await check(0))['comparedTypes'], 0);
  });

  test(
    'expected types detect a disappearing key even at the same count',
    () async {
      Future<Map<String, dynamic>> requireBook(int status) async {
        final result = await cli(dir, [
          'check-cache',
          '--expect-type',
          'Book',
          '--expect-type',
          'Book',
          '--json',
          'read.fetch_quest.yaml',
          'write.fetch_quest.yaml',
        ]);
        expect(
          result.exitCode,
          status,
          reason: '${result.stdout} ${result.stderr}',
        );
        return jsonDecode(result.stdout as String) as Map<String, dynamic>;
      }

      expect((await requireBook(0))['comparedTypeNames'], ['Book']);
      project('read', 'query Q { search { __typename } }', keys: '{Book: []}');
      project(
        'write',
        'mutation M { saveHit { __typename } }',
        keys: '{Book: []}',
      );
      expect(await requireBook(1), {
        'version': 1,
        'ok': false,
        'comparedTypes': 1,
        'comparedTypeNames': ['Author'],
        'missingExpectedTypes': ['Book'],
        'missingReasons': {'Book': 'disabled'},
        'issues': <Object>[],
      });
      final result = await cli(dir, [
        'check-cache',
        '--expect-type',
        'Unknown',
        '--expect-type',
        'Author',
        'read.fetch_quest.yaml',
      ]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('shared cache type Author'));
      expect(result.stderr, contains('shared cache type Unknown'));
      expect(
        (await cli(dir, [
          'check-cache',
          '--expect-type',
          '1!',
          'read.fetch_quest.yaml',
        ])).exitCode,
        64,
      );
    },
  );

  test(
    'missing cache expectations explain direction and absent types',
    () async {
      for (final (name, reason) in [
        ('read', 'readerOnly'),
        ('write', 'writerOnly'),
      ]) {
        final result = await cli(dir, [
          'check-cache',
          '--expect-type',
          'Book',
          '--expect-type',
          'Ghost',
          '--json',
          '$name.fetch_quest.yaml',
        ]);
        expect(result.exitCode, 1);
        expect(jsonDecode(result.stdout as String)['missingReasons'], {
          'Book': reason,
          'Ghost': 'notSelected',
        });
      }
      file('schema.graphql')
          .writeAsStringSync(_schema.replaceFirst('id: ID!', 'code: ID!'));
      project('read', 'query Q { book { title } }');
      final result = await cli(dir, [
        'check-cache',
        '--expect-type',
        'Book',
        '--json',
        'read.fetch_quest.yaml',
        'write.fetch_quest.yaml',
      ]);
      expect(jsonDecode(result.stdout as String)['missingReasons'], {
        'Book': 'unkeyed',
      });
    },
  );

  test('an object with no default ID still participates', () async {
    file('schema.graphql').writeAsStringSync(_schema.replaceAll('id: ID!', ''));
    project('read', 'query Read { book { isbn } }', keys: '{Book: [isbn]}');
    expect((await check(1))['issues'], [containsPair('differentKeys', true)]);
  });

  test('invalid inputs never yield a partial or sensitive report', () async {
    project('write', 'mutation Save { literalSecret }');
    expect(await check(2), {
      'version': 1,
      'ok': false,
      'error': 'invalidManifest',
      'manifest': 2,
    });
    expect((await check(2, ['absent']))['manifest'], 1);
    expect((await cli(dir, ['check-cache'])).exitCode, 64);
    expect((await cli(dir, ['check-cache', '--help'])).exitCode, 0);
  });

  test(
    'object reporting waits for validation, includes paths without keys',
    () {
      final rows = <CacheObject>[];
      void checkObjects(String query) => validate(
        schema: _schema.replaceAll('id: ID!', ''),
        document: query,
        onCacheObject: rows.add,
      );
      expect(
        () => checkObjects('query Q { book { title } } query Bad { missing }'),
        throwsFormatException,
      );
      expect(rows, isEmpty);
      checkObjects('query Q { a: book { title } }');
      expect(rows.single, (
        operation: 'Q',
        kind: 'query',
        path: 'Q.a',
        type: 'Book',
      ));
    },
  );
}
