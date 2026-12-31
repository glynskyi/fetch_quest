import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart' show compile;
import 'package:test/test.dart';

const _schema = '''
scalar Token
type Book {
  "Private description"
  id(format: String = "Private default"): Token! @deprecated(reason: "Private reason")
  sku: Int! @deprecated
  title: String!
  author: Author
}
type Author { id: ID! title: String! }
union Result = Author | Book
type Query { id: ID! book: Book results: [Result!]! }
type Mutation { id: ID! save: Book }
type Subscription { id: ID! changed: Author }
''';

void main() {
  test('shared declaration text counts once across many selected paths', () {
    final scalar = 'Token${"x" * 32768}';
    final usage = <CacheKeyUsage>[];
    validate(
      schema:
          'scalar $scalar type Query { book: Book } type Book { id: $scalar @deprecated }',
      document:
          'query Read { ${List.generate(513, (i) => "b$i: book { __typename id }").join(" ")} }',
      onCacheKeyUsage: usage.add,
      onCacheKeyAdvice: (_) => fail('The key was selected'),
      onCacheRisk: (_) => fail('Unexpected risk'),
      addCacheKeys: true,
    );
    expect(usage, hasLength(513));
    expect(usage.every((item) => item.deprecated), isTrue);
    final coverage = <CacheKeyCoverage>[];
    validate(
      schema:
          'scalar $scalar type Query { book: Book } type Book { id: $scalar @deprecated }',
      document:
          'query Read { ${List.generate(513, (i) => "b$i: book { __typename }").join(" ")} }',
      onCacheKeyCoverage: coverage.add,
    );
    expect(coverage.map((c) => c.usage), usage);
    expect(coverage.every((c) => c.missing), isTrue);
  });

  test('reports guarded, merged and selected keys once per response path', () {
    final usage = <CacheKeyUsage>[];
    final coverage = <CacheKeyCoverage>[];
    validateSources(
      schema: _schema,
      schemaName: 'books.graphql',
      documents: {
        'read.graphql': r'''
          query Read($show: Boolean!) {
            item: book @include(if: $show) { ...Key }
            item: book @skip(if: $show) { formatted: id(format: "Private value") }
            book { ...Key person: author { id } }
          }
        ''',
        'key.graphql': 'fragment Key on Book { id }',
        'write.graphql': '''
          mutation Write { save { title } }
          subscription Watch { changed { id } }
        ''',
      },
      onCacheKeyUsage: usage.add,
      onCacheKeyCoverage: coverage.add,
    );
    expect(coverage.map((c) => c.usage), usage);
    expect(coverage.where((c) => c.missing).map((c) => c.usage.path), [
      'Read.item',
      'Write.save',
    ]);
    expect(coverage.any((c) => c.conflict), isFalse);
    expect(usage.first, (
      operation: 'Read',
      kind: 'query',
      path: 'Read.item',
      type: 'Book',
      field: 'id',
      scalar: 'Token',
      policy: 'candidate',
      deprecated: true,
      file: 'books.graphql',
      line: 4,
      column: 3,
      convertedSdl: false,
    ));
    expect(usage.toString(), isNot(contains('Private')));
    expect(usage.map((u) => (u.kind, u.path, u.policy)), [
      ('query', 'Read.item', 'candidate'),
      ('query', 'Read.book', 'candidate'),
      ('query', 'Read.book.person', 'default'),
      ('mutation', 'Write.save', 'candidate'),
      ('subscription', 'Watch.changed', 'default'),
    ]);
  });

  test(
    'usage precedes risks and advice and leaves wire selections unchanged',
    () {
      const docs = {'read.graphql': 'query Read { results { __typename } }'};
      for (final add in [false, true]) {
        final original = compile(
          _schema,
          'schema.graphql',
          docs,
          addCacheKeys: add,
        );
        final usage = <CacheKeyUsage>[];
        final coverage = <CacheKeyCoverage>[];
        final risks = <CacheSelectionRisk>[];
        final advice = <CacheKeyAdvice>[];
        final result = compile(
          _schema,
          'schema.graphql',
          docs,
          addCacheKeys: add,
          onCacheKeyUsage: (u) {
            expect(risks, isEmpty);
            expect(advice, isEmpty);
            usage.add(u);
          },
          onCacheKeyCoverage: (row) {
            expect(risks, isEmpty);
            expect(advice, isEmpty);
            coverage.add(row);
          },
          onCacheRisk: risks.add,
          onCacheKeyAdvice: advice.add,
        );
        expect(
          result.operations.single.document,
          original.operations.single.document,
        );
        expect(usage.map((u) => (u.type, u.policy, u.deprecated)), [
          ('Author', 'default', false),
          ('Book', 'candidate', true),
        ]);
        expect(advice.single.type, 'Book');
        expect(risks.where((r) => r.field == 'id').length, add ? 0 : 1);
        expect(coverage.map((c) => c.usage), usage);
        expect(coverage.map((c) => c.missing), [!add, true]);
        final alone = <CacheKeyUsage>[];
        validate(
          schema: _schema,
          document: docs.values.single,
          onCacheKeyUsage: alone.add,
        );
        expect(alone, usage);
        final onlyCoverage = <CacheKeyCoverage>[];
        validate(
          schema: _schema,
          document: docs.values.single,
          addCacheKeys: add,
          onCacheKeyCoverage: onlyCoverage.add,
        );
        expect(onlyCoverage, coverage);
      }
    },
  );

  test('guarded occurrences retain conflicts in either order', () {
    for (final selection in ['id: title', 'id(format: "Private")']) {
      for (final configured in [true, false]) {
        final coverage = <CacheKeyCoverage>[];
        final advice = <CacheKeyAdvice>[];
        validate(
          schema: _schema,
          document:
              r'''
            query Read($show: Boolean!) {
              first: book @include(if: $show) { ...Conflict }
              first: book @skip(if: $show) { title }
              last: book @include(if: $show) { title }
              last: book @skip(if: $show) { ...Conflict }
            }
          '''
              'fragment Conflict on Book { $selection }',
          cacheKeys: configured
              ? const {
                  'Book': ['id'],
                }
              : const {},
          addCacheKeys: !configured,
          onCacheKeyCoverage: coverage.add,
          onCacheKeyAdvice: advice.add,
        );
        expect(coverage.map((c) => c.usage.path), ['Read.first', 'Read.last']);
        expect(coverage.every((c) => c.missing && c.conflict), isTrue);
        expect(coverage.toString(), isNot(contains('Private')));
        expect(
          advice.map((a) => a.conflict),
          configured ? isEmpty : [true, true],
        );
      }
    }
  });

  test('project coverage checks composite keys independently', () async {
    final assets = {
      'api.fetch_quest.yaml': '''
schema: schema.graphql
operations: [read.graphql]
cache_keys:
  Book: [sku, title]
  Author: []
''',
      'schema.graphql': _schema,
      'read.graphql': r'''
        query Read($show: Boolean!) {
          book { author { id: title } }
          book { ...Sku title @include(if: $show) }
        }
        fragment Sku on Book { sku }
        mutation Write { save { sku: title title } }
        subscription Watch { changed { title } }
      ''',
    };
    final project = await FetchQuestProject.load(
      'api.fetch_quest.yaml',
      read: (path) async => assets[path]!,
      find: (pattern) =>
          Stream.fromIterable(assets.keys.where(pattern.matches)),
    );
    final coverage = <CacheKeyCoverage>[];
    project.validate(onCacheKeyCoverage: coverage.add);
    expect(
      coverage.map((c) => (c.usage.path, c.usage.field, c.missing, c.conflict)),
      [
        ('Read.book', 'sku', false, false),
        ('Read.book', 'title', true, false),
        ('Read.book.author', 'id', false, false),
        ('Write.save', 'sku', true, true),
        ('Write.save', 'title', false, false),
        ('Watch.changed', 'id', false, false),
      ],
    );
  });

  test('configured keys replace candidates even when already selected', () {
    final usage = <CacheKeyUsage>[];
    validate(
      schema: _schema,
      document: 'query Read { book { id sku } }',
      addCacheKeys: true,
      cacheKeys: const {
        'Book': ['sku', 'title'],
      },
      onCacheKeyUsage: usage.add,
    );
    expect(usage.map((u) => (u.field, u.scalar, u.policy, u.deprecated)), [
      ('sku', 'Int', 'configured', true),
      ('title', 'String', 'configured', false),
    ]);
  });

  test('shared interface IDs retain concrete deprecation and policy', () {
    const schema = '''
      interface Node { id: ID! title: String }
      type Book implements Node { id: ID! @deprecated title: String }
      type Author implements Node { id: ID! title: String }
      type Query { node: Node }
    ''';
    final usage = <CacheKeyUsage>[];
    final risks = <CacheSelectionRisk>[];
    final coverage = <CacheKeyCoverage>[];
    validate(
      schema: schema,
      document: 'query Read { node { title } }',
      cacheKeys: const {
        'Book': ['id'],
      },
      allowDeprecatedImplementations: true,
      onCacheKeyUsage: usage.add,
      onCacheKeyCoverage: coverage.add,
      onCacheRisk: risks.add,
    );
    expect(risks.singleWhere((r) => r.field == 'id').type, 'Node');
    expect(coverage.map((c) => c.usage), usage);
    expect(coverage.every((c) => c.missing && !c.conflict), isTrue);
    expect(usage.map((u) => (u.type, u.policy, u.deprecated)), [
      ('Author', 'default', false),
      ('Book', 'configured', true),
    ]);
  });

  test('a deprecated shared interface key is visible even with an active implementation', () {
    const schema = '''
      interface Node { id: ID! @deprecated title: String }
      type Book implements Node { id: ID! title: String }
      type Query { node: Node }
    ''';
    for (final (selection, insert, missing) in [
      ('title', true, false),
      ('id title', false, false),
      ('id @skip(if: true) title', false, true),
    ]) {
      final usage = <CacheKeyUsage>[];
      final coverage = <CacheKeyCoverage>[];
      validate(
        schema: schema,
        document: 'query Read { node { $selection } }',
        addCacheKeys: insert,
        onCacheKeyUsage: usage.add,
        onCacheKeyCoverage: coverage.add,
      );
      expect(coverage.map((c) => c.usage), usage);
      expect(coverage.map((c) => c.missing), [missing, false]);
      expect(coverage.any((c) => c.conflict), isFalse);
      expect(usage.map((u) => (u.type, u.policy, u.deprecated)), [
        ('Book', 'default', false),
        ('Node', 'shared', true),
      ]);
    }
  });

  test('only eligible IDs can be disabled', () {
    for (final (declaration, eligible) in [
      ('id: ID!', true),
      ('id: Token', true),
      ('id: Int', true),
      ('id(lang: String): String', true),
      ('id(lang: String!): Token', false),
      ('id: [Token]', false),
      ('id: Boolean', false),
      ('id: Float', false),
      ('', false),
    ]) {
      final usage = <CacheKeyUsage>[];
      validate(
        schema:
            'scalar Token type Query { book: Book } type Book { title: String $declaration }',
        document: 'query Read { book { title } }',
        cacheKeys: const {'Book': []},
        onCacheKeyUsage: usage.add,
      );
      expect(
        usage.map((u) => u.policy),
        eligible ? ['disabled'] : isEmpty,
        reason: declaration,
      );
    }
  });
}
