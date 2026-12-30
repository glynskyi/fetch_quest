import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest_builder/fetch_quest_builder.dart';
import 'package:test/test.dart';

const _schema = '''
scalar Bytes
enum Status { READY }
type Query { book(cover: Bytes): Book! }
type Subscription { changed: Book! }
type Book { cover: Bytes! status: Status! }
''';
const _documents = {
  'lib/books/watch.graphql': 'subscription Watch { changed { ...Details } }',
  'lib/books/shared/details.gql': 'fragment Details on Book { cover status }',
  'lib/books/read.graphql':
      r'query Read($cover: Bytes) { book(cover: $cover) { ...Details } }',
};
const _manifest = '''
schema: lib/schema.graphql
operations: [lib/read.graphql]
''';

void main() {
  final builder = fetchQuestBuilder(BuilderOptions.empty);

  test('adds composite keys to wire documents without changing models', () async {
    const schema =
        'type Query { book: Book! } type Book { id: ID! isbn: String! edition: Int! title: String! }';
    const query = 'query Read { book { title } }';
    final generated = generate(
      schema: schema,
      document: query,
      addCacheKeys: true,
      cacheKeys: const {
        'Book': ['isbn', 'edition'],
      },
    );
    expect(generated, contains('__typename'));
    expect(generated, contains('isbn'));
    expect(generated, isNot(contains('final String isbn')));
    await testBuilder(
      builder,
      {
        'app|lib/api.fetch_quest.yaml':
            '${_manifest}add_cache_keys: true\ncache_keys: {Book: [isbn, edition]}\n',
        'app|lib/plain.fetch_quest.yaml': _manifest,
        'app|lib/schema.graphql': schema,
        'app|lib/read.graphql': query,
      },
      outputs: {
        'app|lib/api.fetch_quest.dart': decodedMatches(equals(generated)),
        'app|lib/plain.fetch_quest.dart': decodedMatches(
          equals(generate(schema: schema, document: query)),
        ),
      },
    );
  });

  test('a local JSON snapshot preserves OneOf inputs', () async {
    const json = r'''
{"__schema":{"queryType":{"name":"Query"},"directives":[],"types":[
  {"name":"Query","kind":"OBJECT","interfaces":[],"fields":[
    {"name":"title","type":{"name":"String"},"isDeprecated":false,"args":[
      {"name":"key","type":{"name":"BookKey"},"isDeprecated":false,"defaultValue":null}
    ]}
  ]},
  {"name":"BookKey","kind":"INPUT_OBJECT","isOneOf":true,"inputFields":[
    {"name":"id","type":{"name":"ID"},"defaultValue":null,"isDeprecated":false},
    {"name":"isbn","type":{"name":"String"},"defaultValue":null,"isDeprecated":false}
  ]}
]}}
''';
    const query = r'query Lookup($key: BookKey!) { title(key: $key) }';
    const sdl =
        'type Query { title(key: BookKey): String } input BookKey @oneOf { id: ID isbn: String }';
    await testBuilder(
      builder,
      {
        'app|lib/api.fetch_quest.yaml': _manifest.replaceFirst(
          'schema.graphql',
          'schema.json',
        ),
        'app|lib/schema.json': json,
        'app|lib/read.graphql': query,
      },
      outputs: {
        'app|lib/api.fetch_quest.dart': decodedMatches(
          equals(generate(schema: sdl, document: query)),
        ),
      },
    );
  });

  test(
    'preserves a declared directive and uses the strict date mapping',
    () async {
      const schema = '''
scalar Date
directive @region(code: String!) on QUERY
type Query { today: Date! }
''';
      const query = 'query Today @region(code: "EU") { today }';
      await testBuilder(
        builder,
        {
          'app|lib/api.fetch_quest.yaml':
              '${_manifest}scalars: lib/scalars.yaml\n',
          'app|lib/schema.graphql': schema,
          'app|lib/read.graphql': query,
          'app|lib/scalars.yaml': '''
scalars:
  Date:
    type: DateTime
    import: package:fetch_quest/temporal.dart
    fromJsonFunctionName: readDate
    toJsonFunctionName: writeDate
''',
        },
        outputs: {
          'app|lib/api.fetch_quest.dart': decodedMatches(
            allOf(
              contains('@region(code:'),
              contains('package:fetch_quest/temporal.dart'),
              matches(r'_decodeScalar\(data\["today"\], \w+\.readDate\)'),
            ),
          ),
        },
      );
    },
  );

  test('scalar YAML can reject null encodings for nullable inputs', () async {
    const schema = 'scalar Code type Query { title(code: Code): String }';
    const query = r'query Lookup($code: Code) { title(code: $code) }';
    String expected(bool rejectNullEncoding) => generate(
      schema: schema,
      document: query,
      scalars: {
        'Code': ScalarMapping(
          type: 'String',
          import: 'codecs.dart',
          fromJsonFunctionName: 'readCode',
          toJsonFunctionName: 'writeCode',
          rejectNullEncoding: rejectNullEncoding,
        ),
      },
    );

    await testBuilder(
      builder,
      {
        'app|lib/api.fetch_quest.yaml':
            '${_manifest}scalars: lib/scalars.yaml\n',
        'app|lib/schema.graphql': schema,
        'app|lib/read.graphql': query,
        'app|lib/scalars.yaml': '''
scalars:
  Code:
    type: String
    import: codecs.dart
    fromJsonFunctionName: readCode
    toJsonFunctionName: writeCode
    rejectNullEncoding: true
''',
      },
      outputs: {
        'app|lib/api.fetch_quest.dart': decodedMatches(
          allOf(equals(expected(true)), isNot(equals(expected(false)))),
        ),
      },
    );
  });

  test('only queries can be refreshed by watchQuery', () async {
    await testBuilder(
      builder,
      {
        'app|lib/api.fetch_quest.yaml': _manifest,
        'app|lib/schema.graphql': '''
type Query { count: Int! }
type Mutation { increment: Int! }
type Subscription { changed: Int! }
''',
        'app|lib/read.graphql': '''
query Read { count }
mutation Add { increment }
subscription Watch { changed }
''',
      },
      outputs: {
        'app|lib/api.fetch_quest.dart': decodedMatches(
          allOf(
            contains('implements fq.GraphQLQuery<ReadData>'),
            contains('implements fq.GraphQLMutation<AddData>'),
            contains('implements fq.Subscription<WatchData>'),
          ),
        ),
      },
    );
  });

  test('declares one sibling library per manifest and no other outputs', () {
    Iterable<AssetId> outputs(String path) =>
        expectedOutputs(builder, AssetId('app', path));

    expect(outputs('lib/api/books.fetch_quest.yaml'), [
      AssetId('app', 'lib/api/books.fetch_quest.dart'),
    ]);
    expect(outputs('lib/schema.graphql'), isEmpty);
    expect(outputs('lib/scalars.yaml'), isEmpty);
    expect(outputs('lib/api/books.fetch_quest.dart'), isEmpty);
  });

  test(
    'isolates manifests and matches the core generator byte for byte',
    () async {
      const otherSchema = 'type Query { state: Status! } enum Status { OPEN }';
      const otherQuery = 'query Read { state }';
      final result = await testBuilder(
        builder,
        {
          'app|lib/api/books.fetch_quest.yaml': '''
schema: lib/books/schema.graphql
operations:
  - 'lib/books/**/*.graphql'
  - lib/books/read.graphql
  - 'lib/books/**/*.gql'
scalars: lib/books/scalars.yaml
unknown_enums: preserve
''',
          'app|lib/books/schema.graphql': _schema,
          for (final entry in _documents.entries)
            'app|${entry.key}': entry.value,
          'app|lib/books/scalars.yaml': '''
scalars:
  Bytes:
    type: Uint8List
    typeImport: dart:typed_data
    import: ../codecs.dart
    fromJsonFunctionName: readBytes
    toJsonFunctionName: writeBytes
''',
          'app|lib/shop.fetch_quest.yaml': _manifest,
          'app|lib/schema.graphql': otherSchema,
          'app|lib/read.graphql': otherQuery,
          'app|lib/ignored.graphql': 'query Invalid { missing }',
        },
        outputs: {
          'app|lib/api/books.fetch_quest.dart': generateSources(
            schema: _schema,
            documents: _documents,
            scalars: const {
              'Bytes': ScalarMapping(
                type: 'Uint8List',
                typeImport: 'dart:typed_data',
                import: '../codecs.dart',
                fromJsonFunctionName: 'readBytes',
                toJsonFunctionName: 'writeBytes',
              ),
            },
            unknownEnums: UnknownEnumPolicy.preserve,
          ),
          'app|lib/shop.fetch_quest.dart': generate(
            schema: otherSchema,
            document: otherQuery,
          ),
        },
      );
      expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
    },
  );

  test('directs builder options to the manifest', () {
    expect(
      () => fetchQuestBuilder(
        const BuilderOptions({'schema': 'lib/api.graphql'}),
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          allOf(contains('.fetch_quest.yaml'), contains('schema')),
        ),
      ),
    );
  });

  void fails(
    String name,
    List<String> diagnostics, {
    String manifest = _manifest,
    String? schema = 'type Query { title: String }',
    String? document = 'query Read { title }',
    String? scalars,
    String? redacted,
  }) {
    test(name, () async {
      final result = await testBuilder(builder, {
        'app|lib/api.fetch_quest.yaml': manifest,
        'app|lib/schema.graphql': ?schema,
        'app|lib/read.graphql': ?document,
        'app|lib/scalars.yaml': ?scalars,
      }, outputs: const {});
      expect(result.succeeded, isFalse);
      for (final text in diagnostics) {
        expect(result.errors.join('\n'), contains(text));
      }
      if (redacted != null) {
        expect(result.errors.join('\n'), isNot(contains(redacted)));
      }
    });
  }

  fails(
    'reports the owner of a quoted enum default without emitting a library',
    ['lib/schema.graphql:', 'Query.title(style:)', 'Use HTML without quotes.'],
    schema: 'enum Format { HTML } type Query { title(style: Format = "HTML"): String }',
  );
  fails(
    'keeps the operation location and nested default path in build errors',
    [
      'lib/read.graphql:2:',
      r'Read.$options[0].styles[1]',
      'Use HTML without quotes.',
    ],
    schema: '''
enum Format { HTML TEXT }
input Options { styles: [Format!] }
type Query { title(options: [Options!]): String }
''',
    document: r'''
query Read(
  $options: [Options!] = [{styles: [TEXT, "HTML"]}]
) {
  title(options: $options)
}
''',
  );

  const deprecatedSchema = '''
interface Titled { title: String }
type Query implements Titled { title: String @deprecated }
''';
  fails('rejects deprecated implementations by default', [
    'Cannot deprecate "Query.title"',
  ], schema: deprecatedSchema);
  test('honors the manifest opt-in for deprecated implementations', () async {
    const query = 'query Read { title }';
    final result = await testBuilder(
      builder,
      {
        'app|lib/api.fetch_quest.yaml':
            '${_manifest}allow_deprecated_implementations: true',
        'app|lib/schema.graphql': deprecatedSchema,
        'app|lib/read.graphql': query,
      },
      outputs: {
        'app|lib/api.fetch_quest.dart': generate(
          schema: deprecatedSchema,
          document: query,
          allowDeprecatedImplementations: true,
        ),
      },
    );
    expect(result.succeeded, isTrue, reason: result.errors.join('\n'));
  });

  fails('rejects output overrides', [
    'api.fetch_quest.yaml',
    'Unknown option "output"',
  ], manifest: '${_manifest}output: lib/main.dart');
  fails('reports a missing schema', [
    'Cannot read',
    'lib/schema.graphql',
  ], schema: null);
  fails('reports an unmatched operation', [
    'No operation files matched',
    'lib/read.graphql',
  ], document: null);
  fails('reports the schema location', [
    'schema.graphql:1:',
    'Duplicate type "Query"',
  ], schema: 'type Query { title: String } type Query { count: Int }');
  fails('reports the operation location', [
    'read.graphql:1:',
    'Unknown field "Query.missing"',
  ], document: 'query Read { missing }');
  fails(
    'reports scalar mapping errors',
    ['lib/scalars.yaml', 'Unknown setting "codec"'],
    manifest: '${_manifest}scalars: lib/scalars.yaml',
    scalars: 'scalars: {Bytes: {codec: bytes}}',
  );
  const timestampMapping = '''
scalars:
  Timestamp:
    type: DateTime
    import: time.dart
    fromJsonFunctionName: readTime
    toJsonFunctionName: writeTime
''';
  const mapped = '${_manifest}scalars: lib/scalars.yaml';
  fails(
    'points to the YAML key when a mapped scalar is absent from the schema',
    ['lib/scalars.yaml:2:3:', 'custom scalar declaration for "Timestamp"'],
    manifest: mapped,
    scalars: timestampMapping,
  );
  fails(
    'identifies the invalid codec setting without logging its value',
    ['lib/scalars.yaml:5:5:', 'Invalid fromJsonFunctionName', 'Timestamp'],
    manifest: mapped,
    schema: 'scalar Timestamp type Query { title: String }',
    scalars: timestampMapping.replaceFirst('readTime', 'private.codec'),
    redacted: 'private.codec',
  );
}
