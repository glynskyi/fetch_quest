import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
directive @oneOf on INPUT_OBJECT
directive @match(by: Via!) on FIELD
input Stop { place: String! nearby: Via }
extend input Via { passThrough: Stop }
input Via @oneOf { visit: Stop routes: [[String]] }
type Query { version: Int trip(via: [Via!], origin: Via): Trip }
type Trip { name: String }
''';

Matcher _error(String source, String message) => throwsA(
  isA<FormatException>().having(
    (error) => error.message,
    'diagnostic',
    allOf(contains('$source.graphql:'), contains(message)),
  ),
);

void main() {
  test('unrelated operations leave valid choices out of generated code', () {
    const read = 'query Read { version }';
    expect(
      generate(schema: _schema, document: read),
      generate(schema: 'type Query { version: Int }', document: read),
    );
  });

  for (final entry in const {
    'input Choice @oneOf { id: ID! }': 'Choice.id',
    'input Choice @oneOf { id: ID = null }': 'default value',
    'input Choice @oneOf { id: ID = "A" }': 'default value',
    'input Choice @oneOf @oneOf { id: ID }': 'Duplicate directive',
    'input Choice @oneOf(x: 1) { id: ID }': 'takes no arguments',
    'input Choice @oneOf { id: ID @oneOf }': 'requires an input object',
    'input Choice @oneOf': 'has no fields',
    'input Choice @oneOf { id: ID } extend input Choice @oneOf': 'extension',
    'extend input Via { id: [ID!]! }': 'Via.id',
    'extend input Via { id: ID = null }': 'default value',
    'extend input Via { visit: Stop }': 'Duplicate input',
    'extend type Query { find(by: Via = {}): Int }': 'exactly one',
    'directive @x(via: Via = {visit: null}) on QUERY': 'non-null',
    'input Filter { via: [[Via]] = [[{}]] }': 'exactly one',
  }.entries) {
    test('rejects ${entry.key} even when unused', () {
      expect(
        () => validate(
          schema: '$_schema\n${entry.key}',
          document: 'query Read { version }',
        ),
        _error('schema', entry.value),
      );
    });
  }

  for (final definition in [
    'directive @oneOf(x: Int) on INPUT_OBJECT',
    'directive @oneOf repeatable on INPUT_OBJECT',
    'directive @oneOf on FIELD | INPUT_OBJECT',
  ]) {
    test('rejects redefinition $definition', () {
      expect(
        () => validate(
          schema: '$definition\ntype Query { version: Int }',
          document: 'query Read { version }',
        ),
        _error('schema', '@oneOf on INPUT_OBJECT'),
      );
    });
  }

  for (final entry in const {
    'query EmptyVia { trip(via: [{}]) { __typename } }': 'exactly one',
    'query T { trip(via: {routes: [], visit: null}) { name } }': 'exactly one',
    'query T { trip(via: {routes: [], routes: []}) { name } }': 'exactly one',
    'query T { trip(via: {passThrough: null}) { name } }': 'Via.passThrough',
    'query T { trip(via: {missing: "x"}) { name } }': 'Unknown argument',
    'query T { trip(via: {visit: {}}) { name } }': 'Missing required',
    'query T { trip(via: {visit: {place: "A", nearby: {}}}) { name } }':
        'exactly one',
    'query T { version @match(by: {routes: null}) }': 'Via.routes',
    r'query T($via: Via = {}) { trip(via: [$via]) { name } }': 'exactly one',
    r'query T($v: Stop) { trip(via: {visit: $v}) { name } }': 'non-null type',
    r'query T($v: Stop = {place:"A"}) { trip(via: {visit:$v}) { name } }':
        'non-null type',
    r'query T($r: [[String]]) { version @match(by: {routes:$r}) }':
        'non-null type',
    r'query T($v: ID!) { trip(via: {visit: $v}) { name } }': 'cannot be used',
    r'query T { trip(via: {visit: $v}) { name } }': 'Undefined variable',
    r'query T($v: Stop) { ...F } fragment F on Query { version @match(by: {visit:$v}) }':
        'non-null type',
  }.entries) {
    test('rejects ${entry.key}', () {
      expect(
        () => validate(schema: _schema, document: entry.key),
        _error('operations', entry.value),
      );
    });
  }

  test('allows omission, outer null, singleton lists and nested variables', () {
    validate(
      schema: _schema,
      document: r'''
query T($stop: Stop!, $routes: [[String]]!, $entry: String, $via: Via,
        $fallback: Via! = {visit: {place: "A"}}) {
  a: trip { name }
  b: trip(via: null, origin: null) { name }
  c: trip(via: {visit: $stop}, origin: $via) { name }
  d: trip(via: [{routes: $routes}, {routes: [[null, $entry], null]}, $fallback]) { name }
  e: trip(via: {passThrough: {place: "B", nearby: $via}}) { name }
  version @match(by: {routes: []})
}
''',
    );
  });

  test('generated choices serialize exactly one typed member', () async {
    final dir = Directory.systemTemp.createTempSync('fq_one_of-');
    addTearDown(() => dir.deleteSync(recursive: true));
    File file(String name) => File(p.join(dir.path, name));
    final generated = generate(
      schema:
          '''
$_schema
scalar Code
enum Mode { EXPRESS LOCAL }
input ViaVisit { id: ID! }
input value { key: ID }
extend input Via {
  class: Int class2: Int toJson: Mode _code: Code value: ViaVisit
  list: [Code!] optionalList: [Code] key: value
}
''',
      document: r'''
query Read($via: [Via!], $origin: Via) {
  trip(via: $via, origin: $origin) { name }
}
query Direct($code: Code! = 3) {
  trip(origin: {_code: $code}) { name }
}
''',
      scalars: const {
        'Code': ScalarMapping(
          type: 'int',
          import: 'codec.dart',
          fromJsonFunctionName: 'read',
          toJsonFunctionName: 'write',
        ),
      },
    );
    expect(generated, contains('const factory visit(Stop value)'));
    expect(
      generated,
      contains('const factory routes(List<List<String?>?> value)'),
    );
    file('models.dart').writeAsStringSync(generated);
    file('codec.dart').writeAsStringSync(r'''
int read(String value) => int.parse(value);
String? write(int value) => value < 0 ? null : 'code-$value';
''');
    file('runner.dart').writeAsStringSync(_runner);
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
      '--enable-asserts',
      file('runner.dart').path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}\n${result.stdout}');
  });
}

const _runner = r'''
import 'dart:convert';
import 'package:fetch_quest/fetch_quest.dart';
import 'models.dart';

void main() {
  const stop = Stop(place: 'A');
  const visit = Via.visit(stop);
  const pass = Via.passThrough(stop);
  assert(visit != pass);
  assert((visit as ViaVisit2).value == stop);
  final routes = Via.routes([['R', null], null]);
  final equal = Via.routes([['R', null], null]);
  assert(routes == equal && routes.hashCode == equal.hashCode);
  assert(routes != const Via.routes([]));
  assert(const Read().variables.isEmpty);
  assert(jsonEncode(const Read(origin: Optional.value(null)).variables)
      == '{"origin":null}');
  final read = Read(
    via: Optional.value([visit, pass, routes]),
    origin: const Optional.value(
      Via.visit(Stop(place: 'B', nearby: Optional.value(Via.gql_code(2)))),
    ),
  );
  assert(jsonEncode(read.variables) ==
      '{"via":[{"visit":{"place":"A"}},{"passThrough":{"place":"A"}},'
      '{"routes":[["R",null],null]}],'
      '"origin":{"visit":{"place":"B","nearby":{"_code":"code-2"}}}}');
  assert(const Via.class3(1).toJson()['class'] == 1);
  assert(const Via.class2(1).toJson()['class2'] == 1);
  assert(const Via.toJson2(Mode.EXPRESS).toJson()['toJson'] == 'EXPRESS');
  assert(jsonEncode(const Via.value(ViaVisit(id: 'B')).toJson()) ==
      '{"value":{"id":"B"}}');
  assert(jsonEncode(const Via.key(value2(key: Optional.value('C'))).toJson()) ==
      '{"key":{"key":"C"}}');
  assert(jsonEncode(const Via.optionalList([2, null, -1]).toJson()) ==
      '{"optionalList":["code-2",null,null]}');
  assert(const Direct().variables.isEmpty);
  assert(const Direct(code: Optional.value(4)).variables['code'] == 'code-4');
  const nested = Via.visit(Stop(place: 'A', nearby: Optional.value(Via.gql_code(-1))));
  for (final (bad, path) in [
    (() => const Via.gql_code(-1).toJson(), 'Via._code'),
    (() => const Via.list([2, -1]).toJson(), 'Via.list[1]'),
    (() => const Direct(code: Optional.value(-1)).variables, r'Direct.$code'),
    (() => const Read(via: Optional.value([pass, nested])).variables,
     r'Read.$via[1].visit.nearby._code'),
  ]) {
    try {
      bad();
      throw StateError('Expected invalid member to fail');
    } on ScalarEncodingException catch (error) {
      assert(error.scalar == 'Code' && error.path == path);
      assert(error.cause == null);
    }
  }
  try {
    const Via.class3(2147483648).toJson();
    throw StateError('Expected invalid number to fail');
  } on FormatException {
    // Built-in Int bounds are checked separately from scalar codecs.
  }
}
''';
