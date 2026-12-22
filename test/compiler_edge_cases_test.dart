import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:test/test.dart';

void main() {
  const schema = '''
    input Filter { name: String! rank: Int! = 1 }
    type Query { search(filters: [Filter!]!): [String!]! }
  ''';
  test('merges unordered input fields but preserves list order', () {
    const field = 'search(filters: [{name:"a",rank:2},{name:"b"}])';
    validate(
      schema: schema,
      document:
          'query Merge { $field search(filters: [{rank:2,name:"a"},{name:"b"}]) }',
    );
    expect(
      () => validate(
        schema: schema,
        document:
            'query Conflict { $field search(filters: [{name:"b"},{rank:2,name:"a"}]) }',
      ),
      throwsFormatException,
    );
  });

  test('non-null inputs may use defaults but cannot explicitly send null', () {
    validate(
      schema: schema,
      document: 'query Search { search(filters: {name:"a"}) }',
    );
    expect(
      () => validate(
        schema: schema,
        document: 'query Search { search(filters: {name:"a", rank:null}) }',
      ),
      throwsFormatException,
    );
  });

  group('reused input definitions', () {
    const schema = """
      input Range { z: Int! count: Int! = 2 a: Int! }
      type Query { read(range: Range!, limit: Int! = 1, page: Int!): Int }
    """;
    const first = 'query First { read(range: {z: 1, a: 2}, page: 1) }';

    for (final (args, error) in [
      ('limit: 2', 'Missing required argument or input field "range" on read.'),
      (
        'range: {count: 1}',
        'Missing required argument or input field "z" on range.',
      ),
      (
        'range: {a: 1, z: 1}',
        'Missing required argument or input field "page" on read.',
      ),
      ('page: 1, page: 2', 'Duplicate argument or input field "page".'),
      ('range: {z: 1, z: 2}', 'Duplicate argument or input field "z".'),
      ('count: 1', 'Unknown argument or input field "count" on read.'),
    ]) {
      test('reports the first error for read($args)', () {
        expect(
          () => validate(
            schema: schema,
            document: '$first\nquery Second { read($args) }',
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'diagnostic',
              allOf(startsWith('operations.graphql:2:'), endsWith(error)),
            ),
          ),
        );
      });
    }

    test(
      'keeps argument and input object ordering independent when merging',
      () {
        validate(
          schema: schema,
          document:
              """
        $first
        query Second {
          read(page: 1, range: {a: 1, z: 2})
          read(range: {z: 2, a: 1}, page: 1)
        }
      """,
        );
      },
    );
  });

  test('interface checks allow defaulted extras and report the first required extra', () {
    expect(
      () => validate(
        schema: """
          interface Reader { read(page: Int!): Int }
          type Query implements Reader {
            read(limit: Int! = 1, page: Int!, z: Int!, a: Int!): Int
          }
        """,
        document: 'query Read { read(page: 1, z: 1, a: 2) }',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'diagnostic',
          endsWith('"Query.read" adds required argument "z" to "Reader.read".'),
        ),
      ),
    );
  });

  test('sorted variants retain independent guards and wire aliases', () {
    final program = compile(
      """
      type Query { result: Result! }
      union Result = Zoo | Art
      type Zoo { id: ID! }
      type Art { id: ID! }
    """,
      'schema.graphql',
      {
        'read.graphql': r"""
        query First($hide: Boolean!) {
          result { ... on Zoo { __typename: id } ...Id @skip(if: $hide) }
        }
        query Second { result { ...Id } }
        fragment Id on Result { ... on Art { id } }
      """,
      },
    );
    final first = program.operations.first;
    final second = program.operations.last;
    final guarded = first.fields.single.variants!.cases;
    final plain = second.fields.single.variants!.cases;
    expect(guarded.keys, ['Art', 'Zoo']);
    expect(plain.keys, ['Art', 'Zoo']);
    expect(guarded['Art']!.single.type.isNonNull, isFalse);
    expect(plain['Art']!.single.type.isNonNull, isTrue);
    expect(
      first.document,
      contains(
        r'result { _fqType0: __typename ... on Zoo { __typename: id } ...Id @skip(if: $hide) }',
      ),
    );
    expect(second.document, contains('result { __typename ...Id }'));
  });

  test('variable defaults do not relax nullability of list elements', () {
    expect(
      () => validate(
        schema: schema,
        document: r'query Search($filters: [Filter] = []) { search(filters: $filters) }',
      ),
      throwsFormatException,
    );
  });

  test('detects an unknown implemented interface', () {
    expect(
      () => validate(
        schema: 'type Query implements Missing { a: Int }',
        document: 'query A { a }',
      ),
      throwsFormatException,
    );
  });

  test('handles a truncated string escape as a source error', () {
    expect(
      () => validate(
        schema: schema,
        document: r'query Search { search(filters: {name: "\u',
      ),
      throwsFormatException,
    );
  });

  test('rejects a cycle through a child selection', () {
    expect(
      () => validate(
        schema: 'type Query { child: Query }',
        document: 'query Read { ...Loop } fragment Loop on Query { child { ...Loop } }',
      ),
      throwsFormatException,
    );
  });

  test('a list or nullable field can end recursive input construction', () {
    const document = r'query A($a: Node) { first(node: $a) }';
    const root = 'type Query { first(node: Node): Int }';
    validate(
      schema: '$root input Node { next: Node children: [Node!]! }',
      document: document,
    );
    expect(
      () => validate(
        schema: '$root input Node { next: Node! }',
        document: document,
      ),
      throwsFormatException,
    );
  });

  test('prevents a tiny fragment document from expanding without a bound', () {
    final fragments = [
      for (var i = 0; i < 17; i++)
        'fragment F$i on Query { a { ...F${i + 1} } b { ...F${i + 1} } }',
    ];
    expect(
      () => validate(
        schema: 'type Query { a: Query b: Query n: Int }',
        document:
            'query Read { ...F0 } ${fragments.join(' ')} fragment F17 on Query { n }',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'limit',
          contains('expanded selections'),
        ),
      ),
    );
  });
}
