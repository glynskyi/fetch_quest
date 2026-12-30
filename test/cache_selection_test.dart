import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart' show compile;
import 'package:fetch_quest/src/validation_failure.dart';
import 'package:test/test.dart';

const _schema = '''
scalar Token
enum Kind { SHORT LONG }
interface Node { id: ID! title: String }
type Book implements Node {
  id: ID! title: String author: Author sku: Token region: String
  _fqType0: ID edition(format: String! = "iso"): Int
  tags: [String!] kind: Kind local(language: String!): String
}
type Author implements Node { id: ID! title: String }
union Result = Author | Book
type Query {
  id: ID book(tag: String): Book node: Node results: [Result!]!
}
type Mutation { save: Book }
type Subscription { changed: Book }
''';

const _customIds = '''
scalar Token
interface Node { id: Token! title: String }
type Book implements Node { id(format: String! = "iso"): Token! title: String }
type Author implements Node { id: Token! title: String }
union Result = Author | Book
type Query { id: Token book: Book node: Node results: [Result!]! }
type Subscription { changed: Book }
''';

List<CacheSelectionRisk> _risks(
  String document, {
  String schema = _schema,
  Map<String, List<String>> keys = const {},
  bool add = false,
}) {
  final risks = <CacheSelectionRisk>[];
  validate(
    schema: schema,
    document: document,
    onCacheRisk: risks.add,
    cacheKeys: keys,
    addCacheKeys: add,
  );
  return risks;
}

// Re-parse and audit the emitted wire document independently of the plan.
String _wire(
  String document, {
  String schema = _schema,
  Map<String, List<String>> keys = const {},
}) {
  final result = compile(
    schema,
    'schema.graphql',
    {'read.graphql': document},
    cacheKeys: keys,
    addCacheKeys: true,
  ).operations.single.document;
  expect(
    _risks(result, schema: schema, keys: keys),
    isEmpty,
    reason: result,
  );
  return result;
}

void main() {
  test('reports response paths with source locations across documents', () {
    final docs = {
      'read.graphql': 'query Read { item: book(tag: "secret") { ...More } }',
      'shared fragment.graphql':
          'fragment More on Book {\n  by: author { title }\n}',
    };
    final risks = <CacheSelectionRisk>[];
    final summary = validateSources(
      schema: _schema,
      documents: docs,
      onCacheRisk: (risk) {
        docs.clear();
        risks.add(risk);
      },
    );
    expect(summary, (operationCount: 1, fragmentCount: 1, documentCount: 2));
    expect(risks.map((r) => (r.path, r.type, r.field)), [
      ('Read', 'Query', '__typename'),
      ('Read.item', 'Book', '__typename'),
      ('Read.item', 'Book', 'id'),
      ('Read.item.by', 'Author', '__typename'),
      ('Read.item.by', 'Author', 'id'),
    ]);
    expect(risks.last, (
      operation: 'Read',
      path: 'Read.item.by',
      type: 'Author',
      field: 'id',
      file: 'shared fragment.graphql',
      line: 2,
      column: 3,
      conflict: false,
    ));
    expect(risks.toString(), isNot(contains('secret')));
  });

  test('options change only wire selections and apply before the audit', () {
    const source = 'query Read { book { title } }';
    const keys = {
      'Book': ['sku', 'region', 'edition'],
    };
    final original = generate(schema: _schema, document: source);
    expect(
      generate(schema: _schema, document: source, cacheKeys: keys),
      original,
    );
    final wire = _wire(source, keys: keys);
    expect(
      wire,
      'query Read { __typename book { __typename sku region edition title } }',
    );
    expect(
      generate(
        schema: _schema,
        document: source,
        addCacheKeys: true,
        cacheKeys: keys,
      ),
      original.replaceFirst(source, wire),
    );
    expect(_risks(source, keys: keys, add: true), isEmpty);
    expect(
      _wire(source, keys: {'Book': []}),
      'query Read { __typename book { __typename title } }',
    );
  });

  test('only subscription payloads get additional fields', () {
    expect(
      _wire('subscription Watch { changed { title } }'),
      'subscription Watch { changed { __typename id title } }',
    );
    expect(
      _wire('mutation Save { save { title } }'),
      'mutation Save { __typename save { __typename id title } }',
    );
  });

  test('default id is a single selectable ID, Int or String', () {
    for (final (declaration, eligible) in [
      ('id: ID!', true),
      ('id: Int', true),
      ('id(lang: String): String', true),
      ('id: [ID]', false),
      ('id: Float!', false),
      ('id: Boolean', false),
      ('id: Token', false),
      ('id(lang: String!): ID!', false),
    ]) {
      final schema =
          'scalar Token type Query { book: Book } type Book { title: String $declaration }';
      final wire = _wire('query Read { book { title } }', schema: schema);
      expect(wire.contains(' id '), eligible, reason: declaration);
    }
  });

  test('custom IDs are advisory even with automatic keys enabled', () {
    const source = 'query Read { item: book { title } }';
    for (final add in [false, true]) {
      final advice = <CacheKeyAdvice>[];
      final risks = <CacheSelectionRisk>[];
      validate(
        schema: _customIds,
        document: source,
        addCacheKeys: add,
        onCacheRisk: risks.add,
        onCacheKeyAdvice: advice.add,
      );
      expect(risks, _risks(source, schema: _customIds, add: add));
      expect(risks.every((r) => r.field == '__typename'), isTrue);
      expect(advice.single, (
        operation: 'Read',
        path: 'Read.item',
        type: 'Book',
        field: 'id',
        scalar: 'Token',
        file: 'operations.graphql',
        line: 1,
        column: 14,
        conflict: false,
      ));
    }
    expect(
      _wire(source, schema: _customIds),
      'query Read { __typename item: book { __typename title } }',
    );
  });

  test('advice alone respects concrete variants, guards and merged IDs', () {
    final advice = <CacheKeyAdvice>[];
    validate(
      schema: _customIds,
      document: r'''
        query Read($skip: Boolean!) {
          node { title ... on Author { id @include(if: true) } }
          results { ... on Book { token: id } ... on Author { id @skip(if: $skip) } }
          book { title } book { ...Keys }
          keyed: node { id }
        }
        fragment Keys on Book { id }
        subscription Watch { changed { title } }
      ''',
      onCacheKeyAdvice: advice.add,
    );
    expect(advice.map((a) => (a.path, a.type, a.conflict)), [
      ('Read.node', 'Book', false),
      ('Read.results', 'Author', false),
      ('Read.results', 'Book', false),
      ('Watch.changed', 'Book', false),
    ]);
  });

  test('merged fields point to the occurrence that needs a key', () {
    const source = r'''query Read($show: Boolean!) {
  book @include(if: $show) { id }
  book { title }
}''';
    final missing = _risks(source).singleWhere((r) => r.field == 'id');
    expect((missing.line, missing.column), (3, 3));
    expect(
      _wire(source),
      contains(r'book @include(if: $show) { id } book { __typename id title }'),
    );
  });

  test('missing keys use the target alias across files and guards', () {
    for (final guard in ['', r' @skip(if: $show)']) {
      final risks = <CacheSelectionRisk>[];
      final advice = <CacheKeyAdvice>[];
      validateSources(
        schema: _customIds,
        documents: {
          'read.graphql': r'''query Read($show: Boolean!) {
            __typename
            item: book @include(if: $show) { __typename id }
            ...More
          }''',
          'more.graphql':
              'fragment More on Query {\n  item: book$guard { title }\n}',
        },
        onCacheRisk: risks.add,
        onCacheKeyAdvice: advice.add,
      );
      final risk = risks.single;
      final hint = advice.single;
      expect((risk.file, risk.line, risk.column), ('more.graphql', 2, 3));
      expect((hint.file, hint.line, hint.column), ('more.graphql', 2, 3));
    }
  });

  test('deduplicates guarded paths and points to conflicts privately', () {
    for (final selection in ['id: title', 'id(format: "secret")']) {
      final advice = <CacheKeyAdvice>[];
      validateSources(
        schema: _customIds,
        documents: {
          'read.graphql': r'''query Read($skip: Boolean!) {
            book @skip(if: $skip) { title }
            book @include(if: $skip) { ...Conflict }
            book @include(if: $skip) { title }
          }''',
          'keys.graphql': 'fragment Conflict on Book {\n  $selection\n}',
        },
        addCacheKeys: true,
        onCacheKeyAdvice: advice.add,
      );
      final item = advice.single;
      expect(item.conflict, isTrue);
      expect((item.file, item.line, item.column), ('keys.graphql', 2, 3));
      expect(item.toString(), isNot(contains('secret')));
    }
  });

  test(
    'explicit manifest keys and opt-outs suppress advice per type',
    () async {
      for (final keys in ['[id]', '[title]', '[]']) {
        final assets = {
          'api.fetch_quest.yaml':
              '''
schema: schema.graphql
operations: [read.graphql]
add_cache_keys: true
cache_keys:
  Book: $keys
''',
          'schema.graphql': _customIds,
          'read.graphql': 'query Read { node { title } }',
        };
        final project = await FetchQuestProject.load(
          'api.fetch_quest.yaml',
          read: (path) async => assets[path]!,
          find: (pattern) =>
              Stream.fromIterable(assets.keys.where(pattern.matches)),
        );
        final advice = <CacheKeyAdvice>[];
        final usage = <CacheKeyUsage>[];
        project.validate(
          onCacheKeyAdvice: advice.add,
          onCacheKeyUsage: usage.add,
        );
        expect(advice.single.type, 'Author');
        expect(usage.map((u) => (u.type, u.field, u.policy)), [
          ('Author', 'id', 'candidate'),
          (
            'Book',
            keys == '[title]' ? 'title' : 'id',
            keys == '[]' ? 'disabled' : 'configured',
          ),
        ]);
      }
    },
  );

  test(
    'only single custom scalar IDs selectable without arguments qualify',
    () {
      for (final declaration in [
        'id: ID',
        'id: Int',
        'id: String',
        'id: Float!',
        'id: Boolean',
        'id: [Token]',
        'id: Kind',
        'id(lang: String!): Token',
        'other: Token',
      ]) {
        final advice = <CacheKeyAdvice>[];
        validate(
          schema:
              '''
          scalar Token scalar Float enum Kind { SHORT LONG }
          type Query { book: Book }
          type Book { title: String $declaration }
        ''',
          document: 'query Read { book { title } }',
          onCacheKeyAdvice: advice.add,
        );
        expect(advice, isEmpty, reason: declaration);
      }
    },
  );

  test('uses guaranteed fields through merged, inline and named fragments', () {
    const source = '''query Read { __typename book { title } book { ...Keys } }
fragment Keys on Book { ... on Book { id @include(if: true) __typename @skip(if: false) } }''';
    expect(_wire(source), source);
    expect(
      _wire('query Read { book { alias: id } }'),
      contains('book { __typename id alias: id }'),
    );
    const guarded = r'''query Read($skip: Boolean!) { book { __typename @skip(if: $skip) ...Keys @skip(if: $skip) } }
fragment Keys on Book { id }''';
    expect(_wire(guarded), contains('book { __typename id __typename @skip'));
  });

  test(
    'covers abstract discriminators once and selects only missing members',
    () {
      const source =
          'query Read { node { title } results { ... on Book { id } } }';
      expect(_risks(source).map((r) => (r.path, r.type, r.field)), [
        ('Read', 'Query', '__typename'),
        ('Read.node', 'Node', 'id'),
        ('Read.results', 'Author', 'id'),
      ]);
      expect(
        _wire(source),
        'query Read { __typename node { __typename id title } results { __typename ... on Author { id } ... on Book { id } } }',
      );
      expect(
        _wire(
          source,
          keys: {
            'Book': ['sku'],
            'Author': [],
          },
        ),
        contains('node { __typename ... on Book { sku } title }'),
      );
    },
  );

  test('keeps the abstract discriminator distinct from configured keys', () {
    const source =
        r'query Read($skip: Boolean!) { node { __typename @skip(if: $skip) } }';
    final wire = _wire(
      source,
      keys: {
        'Book': ['_fqType0'],
      },
    );
    expect(wire, contains('_fqType1: __typename __typename'));
    expect(wire, contains('... on Book { _fqType0 }'));
  });

  test('each independently guarded parent guarantees its own keys', () {
    const source = r'''query Read($a: Boolean!, $b: Boolean!) {
      book @include(if: $a) { id __typename }
      book @include(if: $b) { title }
    }''';
    final wire = _wire(source);
    expect(' id '.allMatches(wire), hasLength(2));
    expect(_wire(wire), wire);
  });

  test('merged interfaces use the concrete return type for cache keys', () {
    const schema = '''
      interface P1 { child: N1 }
      interface P2 { child: N2 }
      type P implements P1 & P2 { child: A }
      interface N1 { title: String }
      interface N2 { title: String }
      type A implements N1 & N2 { title: String id: ID }
      type B implements N1 { title: String id: ID }
      type Query { parent: P1 }
    ''';
    const document = r'''query Read($ok: Boolean!) {
      parent { child @include(if: $ok) { title } ... on P2 { child { title } } }
    }''';
    final wire = _wire(document, schema: schema);
    expect(wire, contains('... on A { id }'));
    expect(wire, isNot(contains('... on B')));
    final usage = <CacheKeyUsage>[];
    validate(schema: schema, document: document, onCacheKeyUsage: usage.add);
    expect((usage.single.path, usage.single.type), ('Read.parent.child', 'A'));
  });

  test('reports conflicts through fragments without argument values', () {
    for (final document in [
      'query Read { book { ...F } } fragment F on Book { id: title }',
      'query Read { node { ... on Book { __typename: title } } }',
      'query Read { __typename: book { title } }',
      'query Read { book { edition(format: "secret") } }',
    ]) {
      const keys = {
        'Book': ['id', 'edition'],
      };
      final risks = _risks(document, keys: keys);
      expect(risks.where((r) => r.conflict), hasLength(1), reason: document);
      expect(
        () => _wire(document, keys: keys),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            isNot(contains('secret')),
          ),
        ),
      );
    }
  });

  test(
    'rejects incompatible wire shapes across mutually exclusive variants',
    () {
      const schema = '''
      type Query { result: Result }
      union Result = A | B
      type A { id: ID! }
      type B { id: String! }
    ''';
      const document = 'query Read { result { __typename } }';
      validate(schema: schema, document: document);
      expect(
        () => generate(schema: schema, document: document, addCacheKeys: true),
        throwsFormatException,
      );
    },
  );

  test(
    'validates overrides even for unused objects and disabled generation',
    () {
      for (final (type, fields) in <(String, List<String>)>[
        ('Unknown', []),
        ('Node', []),
        ('Result', []),
        for (final key in [
          'unknown',
          '__typename',
          'author',
          'tags',
          'kind',
          'local',
        ])
          ('Book', [key]),
        ('Book', ['sku', 'sku']),
      ]) {
        expect(
          () => validate(
            schema: _schema,
            document: 'query Read { id }',
            cacheKeys: {type: fields},
          ),
          throwsA(
            isA<ValidationFailure>().having(
              (e) => e.code,
              'code',
              ValidationCode.invalidConfig,
            ),
          ),
        );
      }
    },
  );

  test('no findings escape if an operation or fragment is invalid', () {
    for (final invalid in [
      'query Bad { book { bogus } }',
      'fragment Unused on Book { title }',
      'query Bad { book { title } book { title: id } }',
    ]) {
      final risks = <CacheSelectionRisk>[];
      final advice = <CacheKeyAdvice>[];
      final usage = <CacheKeyUsage>[];
      expect(
        () => validate(
          schema: _customIds,
          document: 'query Read { book { title } } $invalid',
          onCacheRisk: risks.add,
          onCacheKeyAdvice: advice.add,
          onCacheKeyUsage: usage.add,
        ),
        throwsFormatException,
      );
      expect(risks, isEmpty);
      expect(advice, isEmpty);
      expect(usage, isEmpty);
    }
  });

  test('bounds repeated scalar names before returning detailed advice', () {
    final scalar = 'T' * 32768;
    final fields = List.generate(513, (i) => 'x$i: book { title }');

    final reports = <Object>[];
    expect(
      () => validate(
        schema:
            'scalar $scalar type Query { book: Book } '
            'type Book { id: $scalar title: String }',
        document: 'query Read { ${fields.join(' ')} }',
        onCacheKeyAdvice: reports.add,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Expanded cache'),
        ),
      ),
    );
    expect(reports, isEmpty);
  });

  test('bounds alias expansion before returning any findings', () {
    final alias = 'a' * 32768;
    final nested = List.generate(520, (i) => 'x$i: author { title }');
    final query = 'query Read { $alias: book { ${nested.join(' ')} } }';
    final risks = <CacheSelectionRisk>[];
    final usage = <CacheKeyUsage>[];
    expect(
      () => validate(
        schema: _schema,
        document: query,
        onCacheRisk: risks.add,
        onCacheKeyUsage: usage.add,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Expanded cache'),
        ),
      ),
    );
    expect(risks, isEmpty);
    expect(usage, isEmpty);
    expect(
      () => generate(schema: _schema, document: query, addCacheKeys: true),
      throwsFormatException,
    );
  });
}
