import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

const _schema = '''
schema {
  query: Catalog
  mutation: CatalogEdits
}

scalar Date
enum Sort { NAME NEWEST }
input Bounds {
  min: Int!
  max: Int! = 20
}
input Filter {
  bounds: Bounds
  tags: [String!]
  sort: Sort
  since: Date
}

type Catalog {
  items(filter: Filter, limit: Int! = 10): [Item!]!
  item(id: ID!): Item
}
type CatalogEdits {
  revise(id: ID!, filter: Filter): Item
}
type Item {
  id: ID!
  name: String!
}
''';

Matcher _diagnostic(Iterable<Pattern> details) => isA<FormatException>().having(
  (error) => error.message,
  'message',
  allOf(details.map(contains).toList()),
);

void main() {
  group('schema validation', () {
    const cases = [
      (
        name: 'unknown field output type',
        schema: 'type Query { items: [Missing!]! }',
        detail: 'Missing',
      ),
      (
        name: 'unknown field argument type',
        schema: 'type Query { item(filter: Missing): String }',
        detail: 'Missing',
      ),
      (
        name: 'output object used as an input type',
        schema: 'type Query { item(filter: Query): String }',
        detail: 'Query',
      ),
      (
        name: 'invalid default nested in schema arguments',
        schema: '''
input Filter { limit: Int! }
type Query { item(filter: Filter = {limit: "wide"}): String }
''',
        detail: 'Int',
      ),
      (
        name: 'duplicate type',
        schema: 'type Query { name: String } type Query { id: ID }',
        detail: 'Duplicate type',
      ),
      (
        name: 'duplicate field',
        schema: 'type Query { name: String name: String }',
        detail: 'Duplicate field',
      ),
      (
        name: 'unknown explicit root',
        schema: 'schema { query: Missing } type Query { name: String }',
        detail: 'Missing',
      ),
      (
        name: 'no query root',
        schema: 'type Catalog { name: String }',
        detail: 'root',
      ),
      (
        name: 'unknown type in an extension',
        schema: 'type Query { id: ID } extend type Missing { name: String }',
        detail: 'Missing',
      ),
    ];

    for (final entry in cases) {
      test('rejects ${entry.name}', () {
        expect(
          () => validate(schema: entry.schema, document: 'query Read { name }'),
          throwsA(_diagnostic([entry.detail])),
        );
      });
    }

    test('labels a schema error with its actual source location', () {
      expect(
        () => validateSources(
          schema: 'type Query {\n  name: Missing\n}',
          schemaName: 'catalog.graphqls',
          documents: {'read.graphql': 'query Read { name }'},
        ),
        throwsA(_diagnostic([RegExp(r'catalog\.graphqls:2:\d+:'), 'Missing'])),
      );
    });
  });

  group('operation validation', () {
    test(
      'accepts custom roots, aliases, defaults, and nested input values',
      () {
        validate(
          schema: _schema,
          document: r'''
query Browse($limit: Int = 5, $min: Int!) {
  stock: items(
    filter: {bounds: {min: $min}, sort: NEWEST, tags: ["sale"]}
    limit: $limit
  ) {
    itemLabel: name
  }
}
mutation Revise($id: ID!, $filter: Filter = {bounds: {min: 1}}) {
  revise(id: $id, filter: $filter) { id name }
}
''',
        );
      },
    );

    test('accepts a variable default at a required argument', () {
      validate(
        schema: _schema,
        document: r'query Read($id: ID = "sample") { item(id: $id) { id } }',
      );
    });

    test('rejects a mutation when the schema has no mutation root', () {
      expect(
        () => validate(
          schema: 'type Query { name: String }',
          document: 'mutation Change { name }',
        ),
        throwsA(_diagnostic(['mutation', 'root'])),
      );
    });

    const cases = [
      (name: 'unknown field', query: 'items { missing }', detail: 'missing'),
      (name: 'missing object selection', query: 'items', detail: 'items'),
      (
        name: 'scalar with selections',
        query: 'items { name { id } }',
        detail: 'name',
      ),
      (
        name: 'unknown argument',
        query: 'items(extra: 1) { id }',
        detail: 'extra',
      ),
      (name: 'missing argument', query: 'item { id }', detail: 'id'),
      (
        name: 'duplicate argument',
        query: 'item(id: 1, id: 2) { id }',
        detail: 'id',
      ),
      (
        name: 'a null non-null literal',
        query: 'item(id: null) { id }',
        detail: 'null',
      ),
      (
        name: 'an unknown nested field',
        query: 'items(filter: {bounds: {min: 1, unknown: 2}}) { id }',
        detail: 'unknown',
      ),
      (
        name: 'a missing nested field',
        query: 'items(filter: {bounds: {max: 2}}) { id }',
        detail: 'min',
      ),
      (
        name: 'a duplicate nested field',
        query: 'items(filter: {bounds: {min: 1, min: 2}}) { id }',
        detail: 'min',
      ),
      (
        name: 'a wrong enum value',
        query: 'items(filter: {sort: COST}) { id }',
        detail: 'Sort',
      ),
      (
        name: 'a null non-null list member',
        query: 'items(filter: {tags: [null]}) { id }',
        detail: 'null',
      ),
      (
        name: 'conflicting aliases',
        query: 'items { key: id key: name }',
        detail: 'key',
      ),
      (
        name: 'same alias with different arguments',
        query: 'entry: item(id: 1) { id } entry: item(id: 2) { id }',
        detail: 'entry',
      ),
    ];

    for (final entry in cases) {
      test('rejects ${entry.name}', () {
        expect(
          () => validate(
            schema: _schema,
            document: 'query Read { ${entry.query} }',
          ),
          throwsA(_diagnostic([entry.detail])),
        );
      });
    }

    const variableCases = [
      (
        name: 'undefined variable',
        query: r'query Read { item(id: $id) { id } }',
        detail: 'id',
      ),
      (
        name: 'unused variable',
        query: r'query Read($unused: ID) { items { id } }',
        detail: 'unused',
      ),
      (
        name: 'duplicate variable',
        query: r'query Read($id: ID!, $id: ID!) { item(id: $id) { id } }',
        detail: 'id',
      ),
      (
        name: 'nullable variable in a required position',
        query: r'query Read($id: ID) { item(id: $id) { id } }',
        detail: 'id',
      ),
      (
        name: 'variable of the wrong input type',
        query: r'query Read($id: Int!) { item(id: $id) { id } }',
        detail: 'id',
      ),
      (
        name: 'variable with an invalid default',
        query:
            r'query Read($limit: Int = "many") { items(limit: $limit) { id } }',
        detail: 'Int',
      ),
    ];

    for (final entry in variableCases) {
      test('rejects ${entry.name}', () {
        expect(
          () => validate(schema: _schema, document: entry.query),
          throwsA(_diagnostic([entry.detail])),
        );
      });
    }

    test('labels an operation error with its actual source location', () {
      expect(
        () => validateSources(
          schema: _schema,
          documents: {
            'read.graphql': 'query Read {\n  items {\n    missing\n  }\n}',
          },
        ),
        throwsA(_diagnostic(['read.graphql:3:5:', 'missing'])),
      );
    });

    test('rejects duplicate operations across named documents', () {
      expect(
        () => validateSources(
          schema: _schema,
          documents: {
            'second.graphql': 'query Read { items { id } }',
            'first.graphql': 'query Read { items { name } }',
          },
        ),
        throwsA(
          _diagnostic([RegExp(r'second\.graphql:1:\d+:'), 'Duplicate', 'Read']),
        ),
      );
    });
  });

  group('fragment validation', () {
    test('accepts a diamond of same-object fragments across files', () {
      validateSources(
        schema: _schema,
        documents: {
          'operation.graphql': '''
query Browse {
  items {
    ...BrowseItem
    ...DetailItem
    ... on Item { label: name }
  }
}
''',
          'fragments.graphql': '''
fragment BrowseItem on Item { ...Identity }
fragment DetailItem on Item { ...Identity label: name }
fragment Identity on Item { id }
''',
        },
      );
    });

    test('rejects a cycle involving two fragments', () {
      expect(
        () => validate(
          schema: _schema,
          document: '''
query Browse { items { ...Primary } }
fragment Primary on Item { ...Secondary }
fragment Secondary on Item { ...Primary }
''',
        ),
        throwsA(
          _diagnostic([RegExp('cycle', caseSensitive: false), 'Primary']),
        ),
      );
    });

    test('rejects a missing fragment', () {
      expect(
        () => validate(
          schema: _schema,
          document: 'query Browse { items { ...Missing } }',
        ),
        throwsA(_diagnostic(['Missing'])),
      );
    });

    test('rejects a fragment on an unrelated object', () {
      expect(
        () => validate(
          schema: _schema,
          document: '''
query Browse { items { ...Other } }
fragment Other on Catalog { items { id } }
''',
        ),
        throwsA(_diagnostic(['Catalog'])),
      );
    });

    test('rejects an inline fragment on an unrelated object', () {
      expect(
        () => validate(
          schema: _schema,
          document: 'query Read { items { ... on Catalog { items { id } } } }',
        ),
        throwsA(_diagnostic(['Catalog'])),
      );
    });

    test('rejects duplicate fragment definitions across named documents', () {
      expect(
        () => validateSources(
          schema: _schema,
          documents: {
            'a.graphql': '''
query Read { items { ...Summary } }
fragment Summary on Item { id }
''',
            'b.graphql': 'fragment Summary on Item { name }',
          },
        ),
        throwsA(
          _diagnostic([RegExp(r'b\.graphql:1:\d+:'), 'Duplicate', 'Summary']),
        ),
      );
    });
  });

  group('unsupported operations', () {
    const schema = '''
type Query { item: CatalogItem thing: Item }
type Subscription { changed: CatalogItem }
interface Item { id: ID! }
type CatalogItem implements Item { id: ID! }
''';

    const cases = [
      (
        name: 'unknown interface member',
        query: 'query Read { thing { unknown } }',
        detail: 'Item',
      ),
      (
        name: 'undeclared directive',
        query: 'query Read { item @custom(if: true) { id } }',
        detail: 'Unknown directive @custom',
      ),
      (name: 'unnamed operation', query: '{ item { id } }', detail: 'nam'),
      (
        name: 'subscription with multiple root keys',
        query: 'subscription Changed { changed { id } other: changed { id } }',
        detail: 'ubscription',
      ),
    ];

    for (final entry in cases) {
      test('rejects ${entry.name} explicitly', () {
        expect(
          () => validate(schema: schema, document: entry.query),
          throwsA(_diagnostic([entry.detail])),
        );
      });
    }
  });
}
