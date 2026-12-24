import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

void main() {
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
          contains('Cannot deprecate "Book.code" while "Item.code" is active'),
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
