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
  });

  test('reports guarded, merged and selected keys once per response path', () {
    final usage = <CacheKeyUsage>[];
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
    );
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
        final alone = <CacheKeyUsage>[];
        validate(
          schema: _schema,
          document: docs.values.single,
          onCacheKeyUsage: alone.add,
        );
        expect(alone, usage);
      }
    },
  );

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
    validate(
      schema: schema,
      document: 'query Read { node { title } }',
      cacheKeys: const {
        'Book': ['id'],
      },
      allowDeprecatedImplementations: true,
      onCacheKeyUsage: usage.add,
      onCacheRisk: risks.add,
    );
    expect(risks.singleWhere((r) => r.field == 'id').type, 'Node');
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
    for (final insert in [true, false]) {
      final usage = <CacheKeyUsage>[];
      validate(
        schema: schema,
        document: insert
            ? 'query Read { node { title } }'
            : 'query Read { node { id title } }',
        addCacheKeys: insert,
        onCacheKeyUsage: usage.add,
      );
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
