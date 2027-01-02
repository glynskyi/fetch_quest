import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

void main() {
  test('generates __typename and reserves server introspection for fetch', () {
    const schema = 'type Query { version: Int }';
    generate(schema: schema, document: 'query Read { __typename version }');
    for (final selection in [
      '__schema { queryType { name } }',
      '__type(name: "Query") { name }',
    ]) {
      expect(
        () => generate(schema: schema, document: 'query Read { $selection }'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            contains('Unknown field "Query.__'),
          ),
        ),
      );
    }
  });

  test(
    'identifies introspection declarations and references in exported SDL',
    () {
      for (final (sdl, type) in [
        (
          'type Query { version: Int }\ntype __Schema { description: String }',
          '__Schema',
        ),
        ('type Query { kind: [__TypeKind!]! }', '__TypeKind'),
        ('type Query { kind(arg: __Type): String }', '__Type'),
      ]) {
        expect(
          () => generate(schema: sdl, document: 'query Read { __typename }'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              allOf(
                matches(r':\d+:\d+:'),
                contains(type),
                contains('Export SDL'),
                contains('introspection JSON'),
              ),
            ),
          ),
        );
      }
      for (final sdl in [
        'type Query { data: Missing }',
        'type Query { data: __NotAnIntrospectionType }',
        'type Query { __private: String }',
      ]) {
        expect(
          () => generate(schema: sdl, document: 'query Read { __typename }'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(contains('Export SDL')),
            ),
          ),
        );
      }
    },
  );

  test('implementation-only deprecation requires an explicit opt-in', () {
    const schema = '''
type Query { book: Book }
interface Item { code: ID! }
type Book implements Item { code: ID! @deprecated(reason: "Use isbn") isbn: ID! }
''';
    const document = 'query Read { book { code isbn } }';
    expect(
      () => generate(schema: schema, document: document),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'diagnostic',
          allOf(
            contains('schema.graphql:3:'),
            contains(
              'Cannot deprecate "Book.code" while "Item.code" is active',
            ),
            contains('allow_deprecated_implementations: true'),
            contains('allowDeprecatedImplementations: true'),
          ),
        ),
      ),
    );
    final summary = validate(
      schema: schema,
      document: document,
      allowDeprecatedImplementations: true,
    );
    expect(summary.operationCount, 1);
    expect(
      generate(
        schema: schema,
        document: document,
        allowDeprecatedImplementations: true,
      ),
      generate(
        schema: schema.replaceFirst(' @deprecated(reason: "Use isbn")', ''),
        document: document,
      ),
    );
  });

  test('empty schema types report references across merged declarations', () {
    for (final (schema, details) in [
      (
        '''
type GiftCard
type Query { version: Int }
extend type Query { giftCard: GiftCard }
type Wallet { cards: [[GiftCard!]!]! }
union Result = GiftCard | Wallet
''',
        [
          'Type "GiftCard" has no fields',
          'Query.giftCard',
          'Wallet.cards',
          'Result',
        ],
      ),
      (
        '''
input Filter
type Query { find(by: Filter): Int }
input Options { filters: [Filter!] }
directive @search(by: Filter) on FIELD
''',
        [
          'Input "Filter" has no fields',
          'Query.find(by:)',
          'Options.filters',
          '@search(by:)',
        ],
      ),
      ('type Query', ['Type "Query" has no fields', 'query root']),
    ]) {
      expect(
        () => validateSources(
          schema: schema,
          schemaName: 'upstream.graphqls',
          documents: {'read.graphql': 'query Read { missing }'},
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            allOf([
              contains('upstream.graphqls:1:'),
              contains('Check the upstream schema'),
              ...details.map(contains),
            ]),
          ),
        ),
      );
    }
  });

  const invalidImplementations = {
    'code: Int! @deprecated': 'Invalid return type',
    'code: ID! @deprecated(reason: 1)': 'reason',
    'code(key: ID! @deprecated): ID! @deprecated': 'cannot be deprecated',
    'code(key: ID!): ID! @deprecated': 'adds required argument',
  };
  for (final entry in invalidImplementations.entries) {
    test('allowDeprecatedImplementations still rejects ${entry.key}', () {
      expect(
        () => validateSources(
          schema:
              '''
type Query { book: Book }
interface Item { code: ID! }
type Book implements Item { ${entry.key} }
''',
          documents: {'read.graphql': 'query Read { book { code } }'},
          allowDeprecatedImplementations: true,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            contains(entry.value),
          ),
        ),
      );
    });
  }

  test('allows built-in SDL directives alongside custom annotations', () {
    validate(
      schema: '''
directive @external on OBJECT
directive @tag(label: String!) repeatable on OBJECT
type Query @tag(label: "a") @tag(label: "b") @external {
  version: Int
  old(limit: Int! = 10 @deprecated): Int @deprecated(reason: "Use version")
}
enum Sort { NAME OLD @deprecated }
input Filter { order: Sort @deprecated }
scalar Timestamp
extend scalar Timestamp @specifiedBy(url: "https://example.org/timestamp")
''',
      document: 'query Read { version }',
    );
  });

  const invalid = {
    'extend schema @skip(if: true)': '@skip',
    'schema @deprecated { query: Query }': '@deprecated',
    'extend type Query @deprecated': '@deprecated',
    'input Options { n: Int @include(if: false) }': '@include',
    'extend type Query { old: Int @deprecated @deprecated }':
        'Duplicate directive @deprecated',
    'enum Sort { OLD @deprecated(reason: null) }': 'reason',
    'input Options { n: Int @deprecated(message: "Use m") }': 'reason',
    'directive @x(n: Int @deprecated(reason: 1)) on FIELD': 'reason',
    'extend type Query { old(n: Int! @deprecated): Int }':
        'cannot be deprecated',
    'scalar Date @specifiedBy': 'url',
    'scalar Date @specifiedBy(url: 42)': 'url',
    'scalar Date @specifiedBy(url: "a", url: "b")': 'url',
    'scalar ID @specifiedBy(url: "https://example.org/id")': '@specifiedBy',
    'enum Sort @specifiedBy(url: "https://example.org/sort") { NAME }':
        '@specifiedBy',
    'scalar Date @specifiedBy(url: "a") extend scalar Date @specifiedBy(url: "b")':
        'Duplicate directive @specifiedBy',
    'extend type Query { old: Int @oneOf }': '@oneOf',
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      expect(
        () => validateSources(
          schema: 'type Query { version: Int }\n${entry.key}',
          schemaName: 'schema.graphqls',
          documents: {'read.graphql': 'query Read { version }'},
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            allOf(contains('schema.graphqls:2:'), contains(entry.value)),
          ),
        ),
      );
    });
  }
}
