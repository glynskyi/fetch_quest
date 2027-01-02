import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:fetch_quest/src/compiler/diagnostics.dart';
import 'package:fetch_quest/src/compiler/schema.dart';
import 'package:test/test.dart';

void main() {
  test(
    'applies extensions before resolving roots, defaults and variable models',
    () {
      const schema = '''
extend type Catalog { find(filter: Filter = {order: NEWEST}): Sort }
extend enum Sort { NEWEST }
extend input Filter { order: Sort! = NEWEST }
extend schema { mutation: Changes }
schema { query: Catalog }
enum Sort { NAME }
input Filter { text: String }
type Catalog
type Changes { reset: Boolean }
extend input Filter { tags: [String!] }
''';
      final program = compile(schema, 'schema.graphqls', {
        'read.graphql':
            r'query Read($filter: Filter) { find(filter: $filter) }',
        'write.graphql': 'mutation Write { reset }',
      });
      expect(program.enums['Sort'], ['NAME', 'NEWEST']);
      final fields = program.inputs['Filter']!;
      expect(fields.map((f) => f.name), ['text', 'order', 'tags']);
      expect(fields[1].defaultValue, isNotNull);
      validate(schema: schema, document: 'query Read { find(filter: {}) }');
      expect(
        () => validate(
          schema: schema,
          document: 'query Read { find(filter: {order: null}) }',
        ),
        throwsA(_error('Expected Sort!')),
      );
    },
  );

  test('indexes runtime objects including extended members and interfaces', () {
    final schema = Schema(
      parseSource('''
type Query { results: [Result!]! }
type Book implements Node { id: ID! title: String! }
extend type Book implements Titled
type Song implements Node { id: ID! }
interface Titled { title: String }
extend interface Titled implements Node { id: ID! }
interface Node { id: ID! }
interface Unused { code: Int }
extend union Result = Song
union Result = Book
''', 'library.graphqls'),
    );
    expect(schema.fields['Titled']!.keys, ['title', 'id']);
    expect(schema.possibleTypes('Book'), {'Book'});
    expect(schema.possibleTypes('Titled'), {'Book'});
    expect(schema.possibleTypes('Node'), {'Book', 'Song'});
    expect(schema.possibleTypes('Result'), {'Book', 'Song'});
    expect(schema.possibleTypes('Unused'), isEmpty);
    expect(schema.possibleTypes('String'), isEmpty);
  });

  test('allows covariant results and additional optional arguments', () {
    validate(
      schema: '''
type Query { version: Int }
interface Shelf { search(by: String): [Result] item: Node }
type Index implements Shelf {
  search(by: String, limit: Int! = 10): [Book!]!
  item: Book!
}
union Result = Book
interface Node { id: ID! }
type Book implements Node { id: ID! }
''',
      document: 'query Read { version }',
    );
  });

  test('explicit null or empty list stops recursive input defaults', () {
    validate(
      schema: '''
type Query { version: Int }
input Options { child: Options = {child: null} more: [Options!] = [] }
''',
      document: 'query Read { version }',
    );
  });

  const invalid = <String, String>{
    'extend type Query { version: Int }': 'Duplicate field',
    'extend type Query { __typename: Int }': 'Reserved introspection',
    'extend input Query { id: ID }': 'Invalid extension',
    'input Filter { id: ID } extend input Filter { id: ID }': 'Duplicate input',
    'enum Mode { A } extend enum Mode { A }': 'Duplicate enum value',
    'input Filter { id: ID } extend input Filter @oneOf': 'OneOf',
    'extend type Query { items: [Unknown] }': 'Unknown',
    'extend type Query { count(limit: Int = 1.5): Int }': 'expected Int',
    'extend schema { query: Query }': 'Duplicate query root',
    'extend schema { mutation: Query }': 'already used',
    'extend schema { mutation: Missing }': 'Missing',
    'extend type Query { score(min: Float = 1e999): Float }': 'expected Float',
    'directive @limit(n: Int = 0.1) on FIELD': 'expected Int',
    'directive @x on FIELD directive @x on QUERY': 'Duplicate directive',
    'input Filter { title: String! @deprecated }': 'cannot be deprecated',
    'interface A { id: ID } type B implements A { id: ID @deprecated }':
        'Cannot deprecate',
    'union Result': 'no members',
    'union Result = Query extend union Result = Query':
        'Duplicate union member',
    'interface Node { id: ID } union Result = Node': 'Invalid union member',
    'type Page implements Query { version: Int }': 'invalid interface',
    'interface Node implements Node { id: ID }': 'Interface cycle',
    'interface A implements B { id: ID } interface B implements A { id: ID }':
        'Interface cycle',
    'interface A { id: ID } interface B implements A { id: ID } type C implements B { id: ID }':
        'must also implement "A"',
    'interface A { id: ID } type B implements A & A { id: ID }':
        'Duplicate interface',
    'interface A { id: ID } type B implements A { title: String }': 'A.id',
    'interface A { ids: [ID!] } type B implements A { ids: [ID]! }':
        'Invalid return type',
    'interface A { id(x: Int): ID } type B implements A { id(x: Int!): ID }':
        'must accept "x"',
    'interface A { id: ID } type B implements A { id(x: Int!): ID }':
        'required argument "x"',
    'input A { id: ID } extend input A { child: A! }': 'Required input cycle',
    'input A { child: [A] = [{}] }': 'A.child -> A.child',
    'input A { b: B = {} } input B { a: A = {} }': 'A.b -> B.a -> A.b',
  };
  for (final entry in invalid.entries) {
    test('rejects ${entry.key}', () {
      expect(
        () => validateSources(
          schema: 'type Query { version: Int }\n${entry.key}',
          schemaName: 'library.graphqls',
          documents: {'read.graphql': 'query Read { version }'},
        ),
        throwsA(_error(entry.value, source: 'library.graphqls:2:')),
      );
    });
  }
}

Matcher _error(String detail, {String source = ''}) =>
    isA<FormatException>().having(
      (e) => e.message,
      'diagnostic',
      allOf(contains(source), contains(detail)),
    );
