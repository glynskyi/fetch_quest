import 'package:fetch_quest/generator.dart';
import 'package:test/test.dart';

const _query = 'query Read { title }';
const _base = 'type Query { title: String }';

void main() {
  test('validates forward references without adding SDL to the request', () {
    const schema = '''
type Query @flag(value: {ids: 3, format: FULL}) { title: String }
directive @flag(value: Filter!, enabled: Boolean! = true) on OBJECT
input Filter { ids: [ID!]! format: Format! }
enum Format { SHORT }
extend enum Format { FULL }
''';
    expect(
      generate(schema: schema, document: _query),
      generate(schema: _base, document: _query),
    );
  });

  // One independent example per SDL position. Each positive control also
  // has an executable-only negative control at the exact same position.
  const locations = <String, String>{
    'SCHEMA': 'schema @flag { query: Query }',
    'SCALAR': 'scalar Custom @flag',
    'OBJECT': 'type Item @flag { name: String }',
    'FIELD_DEFINITION': 'type Item { name: String @flag }',
    'ARGUMENT_DEFINITION': 'type Item { name(x: Int @flag): String }',
    'INTERFACE': 'interface Item @flag { name: String }',
    'UNION': 'union Result @flag = Query',
    'ENUM': 'enum Format @flag { SHORT }',
    'ENUM_VALUE': 'enum Format { SHORT @flag }',
    'INPUT_OBJECT': 'input Filter @flag { x: Int }',
    'INPUT_FIELD_DEFINITION': 'input Filter { x: Int @flag }',
  };
  for (final (location, application) in [
    ...locations.entries.map((entry) => (entry.key, entry.value)),
    ('ARGUMENT_DEFINITION', 'directive @other(x: Int @flag) on QUERY'),
    ('FIELD_DEFINITION', 'extend type Query { name: String @flag }'),
    (
      'INPUT_FIELD_DEFINITION',
      'input Filter { x: Int } extend input Filter { y: Int @flag }',
    ),
    ('ENUM_VALUE', 'enum Format { SHORT } extend enum Format { LONG @flag }'),
  ]) {
    test('checks $application', () {
      final sdl = '$_base\n$application\ndirective @flag on ';
      validate(schema: '$sdl$location', document: _query);
      _reject(
        '${sdl}FIELD',
        'Invalid location $location for @flag, expected FIELD.',
      );
    });
  }

  test('reports the annotation location on an unfetched field', () {
    _reject(
      '$_base\ntype Secret {\n  token: String @typo\n}',
      'catalog.graphqls:3:18: Unknown directive @typo.',
    );
  });

  for (final (location, definition, extension) in [
    ('SCHEMA', 'schema @tag { query: Query }', 'extend schema @tag'),
    ('SCALAR', 'scalar S @tag', 'extend scalar S @tag'),
    ('OBJECT', 'type T @tag { name: String }', 'extend type T @tag'),
    ('ENUM', 'enum E @tag { A }', 'extend enum E @tag'),
    ('INTERFACE', 'interface I @tag { id: ID }', 'extend interface I @tag'),
    ('UNION', 'union U @tag = Query', 'extend union U @tag'),
    ('INPUT_OBJECT', 'input In @tag { id: ID }', 'extend input In @tag'),
  ]) {
    test('shares non-repeatable $location usage across extensions', () {
      final sdl = '$_base\n$definition\n$extension\ndirective @tag';
      _reject('$sdl on $location', 'Duplicate directive @tag.', line: 3);
      validate(schema: '$sdl repeatable on $location', document: _query);
    });
  }

  test('groups schema extensions even when roots are implicit', () {
    _reject(
      '$_base\nextend schema @tag\nextend schema @tag\ndirective @tag on SCHEMA',
      'Duplicate directive @tag.',
      line: 3,
    );
    validate(
      schema: '$_base\nextend schema @tag\ndirective @tag on SCHEMA',
      document: _query,
    );
  });

  const withArgs = '''
directive @flag(test: Int!, lookup: Lookup, values: [Format!]) repeatable on FIELD_DEFINITION
input Lookup @oneOf { name: String id: ID }
enum Format { FULL }
''';
  String onTitle(String uses) =>
      'type Query { title: String $uses }\n$withArgs';
  test('checks each repeat independently', () {
    validate(
      schema: onTitle(
        '@flag(test: 1) @flag(test: 2, lookup: {id: 1}, values: FULL)',
      ),
      document: _query,
    );
    _reject(onTitle('@flag(test: 1) @flag'), 'Missing required argument');
  });
  const invalid = {
    '@flag': 'Missing required argument or input field "test" on flag.',
    '@flag(test: 1, test: 2)': 'Duplicate argument',
    '@flag(test: 1, unknown: 2)': 'Unknown argument',
    '@flag(test: null)': 'Expected Int!',
    '@flag(test: "secret")': 'expected Int!',
    '@flag(test: 2147483648)': 'expected Int!',
    '@flag(test: 1, lookup: {id: null})': 'must be non-null',
    '@flag(test: 1, lookup: {name: "x", id: 1})': 'requires exactly one field',
    '@flag(test: 1, values: [FULL, null])': 'Expected Format!',
    '@flag(test: 1, values: [FULL, "FULL"])': 'expected Format!',
  };
  for (final entry in invalid.entries) {
    test('checks SDL arguments in ${entry.key}', () {
      _reject(onTitle(entry.key), entry.value);
    });
  }
  test('rejects undeclared federation annotations in incomplete SDL', () {
    _reject(
      'type Query @external { title: String }',
      'Unknown directive @external',
    );
  });

  test('non-repeatable on different fields is legal', () {
    const schema = '''
type Query { title: String @flag }
extend type Query { id: Int @flag }
directive @flag on FIELD_DEFINITION
''';
    validate(schema: schema, document: _query);
    _reject(
      schema.replaceFirst('String @flag', 'String @flag @flag'),
      'Duplicate directive @flag.',
    );
  });

  test('allows constant custom scalar structures and checks nested keys', () {
    const schema =
        '''
$_base
extend schema @link(import: [{name: "@tag", as: "@alias"}])
directive @link(import: [Entry]) on SCHEMA
scalar Entry
''';
    validate(schema: schema, document: _query);
    _reject(
      schema.replaceFirst('as:', 'name:'),
      'Duplicate input field "name"',
    );
    _reject(schema.replaceFirst('"@alias"', r'$arg'), 'variable');
  });

  test('keeps structured scalar inputs in operations explicit', () {
    const schema = '''
scalar Json
directive @data(value: Json! = {nested: [1, 2]}) on OBJECT | FIELD
type Query @data(value: {nested: [3]}) { title: String }
''';
    validate(
      schema: schema,
      document: r'query Read($raw: Json!) { title @data(value: $raw) }',
    );
    for (final literal in ['{nested: [3]}', '[3]', r'{nested: $missing}']) {
      expect(
        () => validate(
          schema: schema,
          document: 'query Read { title @data(value: $literal) }',
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'diagnostic',
            contains('expected Json!'),
          ),
        ),
      );
    }
  });

  group('cycles through directive arguments', () {
    for (final additional in [
      'directive @a(x: Int @a) on ARGUMENT_DEFINITION',
      'directive @a(x: Int @b) on ARGUMENT_DEFINITION directive @b(y: ID @a) on ARGUMENT_DEFINITION',
      'directive @a(x: [Filter]) on INPUT_FIELD_DEFINITION input Filter { next: Filter } extend input Filter { a: String @a }',
      'directive @a(x: Filter) on ENUM_VALUE input Filter { item: [Kind] } enum Kind { VALUE @a }',
      'directive @a(x: Custom) on SCALAR scalar Custom @a',
      'directive @a(x: Filter) on INPUT_OBJECT input Filter @a { q: String }',
    ]) {
      test(
        additional,
        () => _reject('$_base\n$additional', 'Directive cycle: @a'),
      );
    }

    test('distinguishes a recursive input from a directive cycle', () {
      validate(
        schema:
            '''
$_base
directive @apply(x: Filter @sample) on OBJECT
directive @sample on ARGUMENT_DEFINITION | INPUT_FIELD_DEFINITION
input Filter { next: [Filter!] @sample }
''',
        document: _query,
      );
    });
  });
}

void _reject(String schema, String message, {int? line}) {
  final expected = isA<FormatException>().having(
    (error) => error.message,
    'diagnostic',
    allOf(
      startsWith(
        line == null ? 'catalog.graphqls:' : 'catalog.graphqls:$line:',
      ),
      contains(message),
      isNot(contains('secret')),
    ),
  );
  expect(
    () => validateSources(
      schema: schema,
      schemaName: 'catalog.graphqls',
      documents: const {'read.graphql': _query},
    ),
    throwsA(expected),
  );
}
