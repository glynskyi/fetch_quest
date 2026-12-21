import 'package:fetch_quest/generator.dart';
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

  test('variable defaults do not relax nullability of list elements', () {
    expect(
      () => validate(
        schema: schema,
        document:
            r'query Search($filters: [Filter] = []) { search(filters: $filters) }',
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
        document:
            'query Read { ...Loop } fragment Loop on Query { child { ...Loop } }',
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
