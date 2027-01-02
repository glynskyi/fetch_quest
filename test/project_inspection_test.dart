import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/cli.dart';

const _schema = '''
type Query { shelf(filter: Filter): [Book!]! item(id: ID): Book lookup: [Result!]! }
type Mutation { save(text: String): Book! }
type Subscription { changed: Book! }
type Book { title: String! summary: String author: Author pages: [[Int!]!]! }
type Author { name: String! }
union Result = Book | Author
input Filter { next: [Filter!] order: Order }
enum Order { FIRST LAST }
''';

const _read = r'''
  query Read($filter: Filter) { shelf(filter: $filter) { ...Card } }
  query Unrelated { item { summary } }
  fragment Card on Book { title }
''';

void main() {
  final cli = setUpCli();
  late Directory dir;
  File file(String name) => File(p.join(dir.path, name));
  void project(String name, String query, {String schema = _schema}) {
    file('$name.schema.graphql').writeAsStringSync(schema);
    file('$name.graphql').writeAsStringSync(query);
    file('$name.fetch_quest.yaml').writeAsStringSync('''
schema: $name.schema.graphql
operations: [$name.graphql]
''');
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('fq inspections ');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  Future<Map<String, dynamic>> report(int status, List<String> args) async {
    final result = await cli(dir, [...args, '--json']);
    expect(
      result.exitCode,
      status,
      reason: '${result.stdout} ${result.stderr}',
    );
    expect(result.stderr, isEmpty);
    expect(result.stdout, isNot(contains('PRIVATE')));
    expect(result.stdout, isNot(contains(dir.path)));
    expect(dir.listSync().where((e) => e.path.endsWith('.dart')), isEmpty);
    final data = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    expect(data['version'], 1);
    expect(data['ok'], status == 0);
    return data;
  }

  group('compare-operations', () {
    const args = [
      'compare-operations',
      'before.fetch_quest.yaml',
      'after.fetch_quest.yaml',
    ];
    Future<List<dynamic>> changes(int status) async =>
        (await report(status, args))['changes'] as List;

    test('a new required mutation argument triggers review without printing values', () async {
      project('before', 'mutation Save { save(text: "PRIVATE") { title } }');
      project(
        'after',
        r'mutation Save($text: String!) { save(text: $text) { title } }',
      );
      final change = (await changes(1)).single;
      expect(change['operation'], 'Save');
      expect(change['requiresReview'], isTrue);
      expect(change['inputs'], [
        {
          'path': r'$text',
          'before': null,
          'after': {'type': 'String!', 'required': true, 'hasDefault': false},
        },
      ]);
      final text = await cli(dir, args);
      expect(text.stdout, contains(r'$text  absent -> String! (required)'));
      expect(text.stdout, isNot(contains('PRIVATE')));
    });

    test(
      'only operations reaching a recursive changed input are affected',
      () async {
        project('before', _read);
        project(
          'after',
          _read,
          schema: _schema
              .replaceFirst(
                'next: [Filter!]',
                'next: [Filter] count: Int! note: String! = "PRIVATE"',
              )
              .replaceFirst('FIRST LAST', 'LAST'),
        );
        final change = (await changes(1)).single;
        expect(change['operation'], 'Read');
        expect(change['documentChanged'], isFalse);
        expect(change['changedInputTypes'], ['Order']);
        final inputs = change['inputs'] as List;
        expect(inputs.map((i) => i['path']), [
          'Filter.count',
          'Filter.next',
          'Filter.note',
        ]);
        expect(inputs[0]['after']['required'], isTrue);
        expect(inputs[1]['before']['type'], '[Filter!]');
        expect(inputs[1]['after']['type'], '[Filter]');
        expect(inputs[2]['after']['required'], isFalse);
        expect(inputs[2]['after']['hasDefault'], isTrue);
      },
    );

    test('ignores declaration order but notices OneOf and changed variable defaults', () async {
      project('before', _read);
      project(
        'after',
        _read,
        schema: _schema
            .replaceFirst('FIRST LAST', 'LAST FIRST')
            .replaceFirst(
              'next: [Filter!] order: Order',
              'order: Order next: [Filter!]',
            ),
      );
      expect(await changes(0), isEmpty);
      project(
        'after',
        _read,
        schema: _schema.replaceFirst('input Filter {', 'input Filter @oneOf {'),
      );
      expect((await changes(1)).single['changedInputTypes'], ['Filter']);
      const query = r'query Q($id: ID!) { item(id: $id) { title } }';
      project('before', query.replaceFirst('ID!', 'ID! = "PRIVATE"'));
      project('after', query);
      final input = (await changes(1)).single['inputs'].single;
      expect(input['before']['required'], isFalse);
      expect(input['after']['required'], isTrue);
    });

    test('fragment edits and additions are informational, removals require review', () async {
      project('before', _read);
      project(
        'after',
        '${_read.replaceFirst('title', 'summary')} query Extra { item { title } }',
      );
      final diff = await changes(0);
      expect(diff.map((e) => e['operation']), ['Extra', 'Read']);
      expect(diff.last['inputs'], isEmpty);
      expect(diff.last['documentChanged'], isTrue);
      expect(diff.first['beforeKind'], isNull);
      project('after', 'query Unrelated { item { summary } }');
      expect((await changes(1)).single['afterKind'], isNull);
      project(
        'after',
        _read.replaceFirst(
          'query Unrelated { item',
          'subscription Unrelated { changed',
        ),
      );
      expect((await changes(1)).single['afterKind'], 'subscription');
    });

    test('compares reachable defaults on request without leaking values', () async {
      const base = '''
        input Params { limit: Int! = 10 note: String = "PRIVATE" }
        type Query { books(p: Params): Int }
      ''';
      const query =
          r'query Q($p: Params = {limit: 2, note: "PRIVATE"}) { books(p: $p) }';
      const flags = [...args, '--compare-defaults'];
      project('before', query, schema: base);
      project('after', query, schema: base.replaceFirst('10', '20'));
      expect(await changes(0), isEmpty);
      final change = (await report(1, flags))['changes'].single;
      expect(change['documentChanged'], isFalse);
      expect(change['requiresReview'], isTrue);
      expect(change['changedDefaults'], ['Params.limit']);
      expect(change['inputs'], isEmpty);
      project(
        'after',
        query.replaceFirst(
          'limit: 2, note: "PRIVATE"',
          'note: "PRIVATE", limit: 2',
        ),
        schema: base,
      );
      expect((await report(0, flags))['ok'], isTrue);
      project('after', query.replaceFirst('PRIVATE', 'PRIVATE2'), schema: base);
      expect((await report(1, flags))['changes'].single['changedDefaults'], [
        r'$p',
      ]);
      final plain = await cli(dir, flags);
      expect(plain.stdout, contains(r'$p changed default value'));
      expect(plain.stdout, isNot(contains('PRIVATE')));
    });

    test('keeps list order and distinguishes null defaults from omission', () async {
      const schema =
          'input Params { items: [Int] = [1, 2] note: String = null } type Query { books(p: Params): Int }';
      const query = r'query Q($p: Params) { books(p: $p) }';
      project('before', query, schema: schema);
      project(
        'after',
        query,
        schema: schema
            .replaceFirst('[1, 2]', '[2, 1]')
            .replaceFirst(' = null', ''),
      );
      final diff = (await report(1, [
        ...args,
        '--compare-defaults',
      ]))['changes'].single;
      expect(diff['changedDefaults'], ['Params.items']);
      expect(diff['inputs'].single['path'], 'Params.note');
    });

    const outputFlags = [...args, '--compare-outputs'];
    const both = [...outputFlags, '--compare-defaults'];

    Future<ProjectInspection> inspect(String name) async =>
        (await FetchQuestProject.load(
          '$name.fetch_quest.yaml',
          read: (path) => file(path).readAsString(),
          find: (_) => Stream.value('$name.graphql'),
        )).inspect();

    test('separates omitted arguments from selected types through a shared fragment', () async {
      const schema = '''
        type Query { catalog: Catalog! version: Int }
        type Catalog { books(first: Int! = 10): [Book!]! unused: String }
        type Book { title: String! summary: String }
      ''';
      const query = '''
        query Shelf { catalog { ...Page ...Page } }
        query Count { version }
        fragment Page on Catalog { titles: books { ...Card } }
        fragment Card on Book { label: title }
      ''';
      project('before', query, schema: schema);
      project(
        'after',
        query,
        schema: schema
            .replaceFirst('10', '20')
            .replaceFirst('[Book!]!', '[Book]')
            .replaceFirst('summary: String', 'summary: ID!')
            .replaceFirst('unused: String', 'unused: [Float]'),
      );
      expect(await changes(0), isEmpty);
      final defaults = (await report(1, [
        ...args,
        '--compare-defaults',
      ]))['changes'].single;
      expect(defaults['changedDefaults'], ['catalog.titles(first:)']);
      expect(defaults, isNot(contains('outputs')));
      final output = (await report(1, outputFlags))['changes'].single;
      expect(output['operation'], 'Shelf');
      expect(output['documentChanged'], isFalse);
      expect(output, isNot(contains('changedDefaults')));
      expect(output['outputs'], [
        {
          'path': 'catalog.titles',
          'code': 'nullabilityChanged',
          'severity': 'breaking',
          'before': '[Book!]!',
          'after': '[Book]',
        },
      ]);
      final result = (await report(1, both))['changes'].single;
      expect(result['changedDefaults'], defaults['changedDefaults']);
      expect(result['outputs'], output['outputs']);
      final plain = await cli(dir, both);
      expect(plain.stdout, contains('Shelf  inputs and outputs changed'));
      expect(plain.stdout, contains('catalog.titles  [Book!]! -> [Book]'));
      expect(plain.stdout, isNot(contains('10')));
      expect(plain.stdout, isNot(contains('20')));
      final old = await inspect('before');
      final next = await inspect('after');
      final diff = next
          .changesFrom(old, compareDefaults: true, compareOutputs: true)
          .single;
      expect(diff.outputs.single.severity, OutputSeverity.breaking);
      expect(diff.changedDefaults, ['catalog.titles(first:)']);
      expect(diff.outputs.clear, throwsUnsupportedError);
      expect(diff.changedDefaults.clear, throwsUnsupportedError);
      expect(
        old.changesFrom(next, compareOutputs: true).single.requiresReview,
        isFalse,
      );
    });

    test('ignores bound arguments, including explicit null and variable references', () async {
      const schema = '''
        type Query { book(note: String = "PRIVATE", filter: Filter = {ids: [1,2], active: true}): String }
        input Filter { ids: [Int] active: Boolean }
      ''';
      const query = r'''
        query Page($n: String) {
          omitted: book
          literal: book(note: "explicit")
          cleared: book(note: null)
          bound: book(note: $n)
        }
      ''';
      project('before', query, schema: schema);
      final after = schema
          .replaceFirst('PRIVATE', 'PRIVATE2')
          .replaceFirst('ids: [1,2], active: true', 'active: true, ids: [1,2]');
      project('after', query, schema: after);
      final change = (await report(1, both))['changes'].single;
      expect(change['changedDefaults'], ['omitted(note:)']);
      project('after', query, schema: after.replaceFirst('[1,2]', '[2,1]'));
      expect((await report(1, both))['changes'].single['changedDefaults'], [
        'bound(filter:)',
        'cleared(filter:)',
        'literal(filter:)',
        'omitted(filter:)',
        'omitted(note:)',
      ]);
      project(
        'after',
        query.replaceFirst('omitted: book', 'omitted: book(note: null)'),
        schema: after,
      );
      expect(
        (await report(0, both))['changes'].single['documentChanged'],
        isTrue,
      );
    });

    test('tracks added and removed defaults including null, on mutations and subscriptions', () async {
      const schema = '''
        type Query { alive: Boolean }
        type Mutation { save(limit: Int = 10): Boolean }
        type Subscription { updates(note: String): String }
      ''';
      const ops = 'mutation M { put: save } subscription S { feed: updates }';
      project('before', ops, schema: schema);
      project(
        'after',
        ops,
        schema: schema
            .replaceFirst(' = 10', '')
            .replaceFirst('note: String', 'note: String = null'),
      );
      final diff = (await report(1, both))['changes'] as List;
      expect(diff.map((op) => op['changedDefaults']), [
        ['put(limit:)'],
        ['feed(note:)'],
      ]);
    });

    test('checks every list depth, conditional fields, leaves and container shape', () async {
      const query =
          r'query Q($ok: Boolean!) { item { pages label: title @include(if: $ok) summary } }';
      project('before', query);
      project(
        'after',
        query,
        schema: _schema
            .replaceFirst('[[Int!]!]!', '[[Int]!]!')
            .replaceFirst('title: String!', 'title: String')
            .replaceFirst('summary: String', 'summary: ID'),
      );
      final diff =
          (await report(1, outputFlags))['changes'].single['outputs'] as List;
      expect(diff.map((e) => e['path']), [
        'item.label',
        'item.pages',
        'item.summary',
      ]);
      expect(diff.map((e) => e['code']), [
        'nullabilityChanged',
        'nullabilityChanged',
        'typeChanged',
      ]);
      expect(diff.every((e) => e['severity'] == 'breaking'), isTrue);
      project(
        'after',
        query,
        schema: _schema.replaceFirst('[[Int!]!]!', '[Int!]!'),
      );
      expect(
        (await report(
          1,
          outputFlags,
        ))['changes'].single['outputs'].single['code'],
        'typeChanged',
      );
    });

    test('compares edited selections without reporting unrelated keys or removed subtrees twice', () async {
      project('before', 'query Q { item { title author { name } } }');
      project(
        'after',
        r'query Q($ok: Boolean!) { item { title @include(if: $ok) summary } }',
      );
      final diff =
          (await report(1, outputFlags))['changes'].single['outputs'] as List;
      expect(diff.map((e) => e['path']), ['item.author', 'item.title']);
      expect(diff.map((e) => e['code']), [
        'fieldRemoved',
        'conditionalChanged',
      ]);
      expect(diff.first['after'], isNull);
    });

    test(
      'qualifies variant paths and flags removed members without inner noise',
      () async {
        const query = '''
        query Search { hits: lookup { ... on Book { label: title } ... on Author { label: name } } }
      ''';
        project('before', query);
        project(
          'after',
          query,
          schema: _schema.replaceFirst('Book | Author', 'Author | Book'),
        );
        expect((await report(0, both))['changes'], isEmpty);
        project(
          'after',
          query,
          schema: _schema
              .replaceFirst('title: String!', 'title: String')
              .replaceFirst('name: String!', 'name: String'),
        );
        final branches =
            (await report(1, outputFlags))['changes'].single['outputs'] as List;
        expect(branches.map((e) => e['path']), [
          'hits<Author>.label',
          'hits<Book>.label',
        ]);
        project(
          'after',
          'query Search { hits: lookup { ... on Book { label: title } } }',
          schema: _schema.replaceFirst('Book | Author', 'Book'),
        );
        final removal = (await report(
          1,
          outputFlags,
        ))['changes'].single['outputs'].single;
        expect(removal['removedMembers'], ['Author']);
        expect(removal['code'], 'possibleTypesChanged');
      },
    );

    test('reports new abstract members and tightened lists as non-blocking warnings', () async {
      const schema = '''
        interface Node { id: ID! }
        type Book implements Node { id: ID! }
        type Query { nodes: [Node] }
      ''';
      const query = 'query Read { nodes { id } }';
      project('before', query, schema: schema);
      project(
        'after',
        query,
        schema:
            '${schema.replaceFirst('[Node]', '[Node!]!')} type User implements Node { id: ID! }',
      );
      final diff = (await report(0, outputFlags))['changes'].single;
      expect(diff['requiresReview'], isFalse);
      expect(diff['outputs'].last['addedMembers'], ['User']);
      expect(diff['outputs'].first['severity'], 'warning');
      final actions = await cli(dir, [...outputFlags, '--github-actions']);
      expect(actions.exitCode, 0);
      expect('::warning '.allMatches(actions.stdout as String), hasLength(2));
      expect(actions.stdout, isNot(contains('::error')));
    });

    test(
      'uses previous enum policy and ignores reordering and unselected enums',
      () async {
        const schema =
            'type Query { size: Size } enum Size { S M } enum Extra { X }';
        const query = 'query Read { size }';
        project('before', query, schema: schema);
        project(
          'after',
          query,
          schema: schema.replaceFirst('S M', 'M S').replaceFirst('X', 'X Y'),
        );
        expect((await report(0, both))['changes'], isEmpty);
        project('after', query, schema: schema.replaceFirst('S M', 'S L M A'));
        final added = (await report(
          1,
          both,
        ))['changes'].single['outputs'].single;
        expect(added['code'], 'enumValuesChanged');
        expect(added['addedMembers'], ['A', 'L']);
        file(
          'before.fetch_quest.yaml',
        ).writeAsStringSync('unknown_enums: preserve\n', mode: FileMode.append);
        final warning = (await report(
          0,
          both,
        ))['changes'].single['outputs'].single;
        expect(warning['severity'], 'warning');
        project('after', query, schema: schema.replaceFirst('S M', 'S'));
        final removed = (await report(
          1,
          both,
        ))['changes'].single['outputs'].single;
        expect(removed['removedMembers'], ['M']);
      },
    );

    test('keeps invalid manifests failing and locates deleted declarations on old response paths', () async {
      const query =
          'query Q { item { ...Card } } fragment Card on Book { label: title summary }';
      project('before', query);
      project(
        'after',
        query,
        schema: _schema.replaceFirst('title: String! summary: String ', ''),
      );
      final error = await report(2, outputFlags);
      expect(error['manifest'], 2);
      expect(error['error'], 'invalidManifest');
      expect(error, isNot(contains('changes')));
      final removed = error['removedFields'] as List;
      expect(removed.map((e) => e['path']), ['item.label', 'item.summary']);
      expect(removed.first['before'], 'String!');
      expect(removed.first['after'], isNull);
      final actions = await cli(dir, [...outputFlags, '--github-actions']);
      expect(actions.exitCode, 2);
      expect(
        actions.stdout,
        contains('::error title=Fetch Quest::Q  item.label'),
      );
      project('after', 'query Bad { PRIVATE }');
      expect(await report(2, outputFlags), isNot(contains('removedFields')));
      project('after', query, schema: 'type Query { PRIVATE');
      expect(await report(2, outputFlags), isNot(contains('removedFields')));
    });

    test('keeps GitHub Actions annotations value-free and separate from JSON', () async {
      const query = 'query Read { alias: title }';
      const schema =
          'type Query { title(prefix: String = "PRIVATE%0A::warning::"): String! }';
      project('before', query, schema: schema);
      project(
        'after',
        query,
        schema: schema
            .replaceFirst('PRIVATE', 'PRIVATE2')
            .replaceFirst('String!', 'String'),
      );
      final actions = await cli(dir, [...both, '--github-actions']);
      expect(actions.exitCode, 1);
      expect(
        actions.stdout,
        contains(
          '::error title=Fetch Quest::Read  alias(prefix:) changed default value',
        ),
      );
      expect(
        actions.stdout,
        contains('::error title=Fetch Quest::Read  alias  String! -> String'),
      );
      expect(actions.stdout, isNot(contains('PRIVATE')));
      expect(actions.stdout, isNot(contains('::warning::')));
      expect(actions.stdout, isNot(contains(dir.path)));
      expect(
        (await cli(dir, [...both, '--github-actions', '--json'])).exitCode,
        64,
      );
    });

    test('uses the resolving object for interface argument defaults', () async {
      const schema = '''
        interface Node { title(max: Int = 1): String }
        type Book implements Node { title(max: Int = 5): String }
        type Movie implements Node { title(max: Int = 7): String }
        type Query { nodes: [Node] }
      ''';
      const query = 'query Read { nodes { label: title } }';
      project('before', query, schema: schema);
      project('after', query, schema: schema.replaceFirst('= 5', '= 8'));
      final diff = (await report(1, both))['changes'].single;
      expect(diff['changedDefaults'], ['nodes<Book>.label(max:)']);
      expect(diff, isNot(contains('outputs')));
    });

    test('rejects invalid snapshots and wrong arity', () async {
      project('before', _read);
      project('after', 'query Bad { PRIVATE }');
      final data = await report(2, args);
      expect(data['manifest'], 2);
      expect(data['error'], 'invalidManifest');
      expect(data, isNot(contains('changes')));
      expect((await cli(dir, args.take(2).toList())).exitCode, 64);
    });
  });

  group('check-fixture', () {
    const args = [
      'check-fixture',
      '--config',
      'app.fetch_quest.yaml',
      '--operation',
      'Read',
      '--input',
      'reply.json',
    ];
    Future<List<dynamic>> issues(
      int status,
      Object data, {
      bool inner = false,
    }) async {
      file('reply.json')
          .writeAsStringSync(jsonEncode(inner ? data : {'data': data}));
      return (await report(status, [
            ...args,
            if (inner) '--data-only',
          ]))['issues']
          as List;
    }

    test('reports every missing field, including nullable keys, across aliases and indices', () async {
      project('app', r'''
        query Read($show: Boolean!) {
          list: shelf { ...Card author { name } }
          item { title @include(if: $show) summary @skip(if: true) }
        }
        fragment Card on Book { label: title summary }
      ''');
      final found = await issues(1, {
        'list': [
          {'author': <String, Object?>{}},
          {'label': 'PRIVATE', 'summary': null},
        ],
        'item': <String, Object?>{},
      });
      expect(found, [
        for (final path in [
          'list[0].label',
          'list[0].summary',
          'list[0].author.name',
          'list[1].author',
        ])
          {'path': path, 'code': 'missingField'},
      ]);
      final text = await cli(dir, args);
      expect(text.exitCode, 1);
      expect(text.stderr, contains('list[0].author.name'));
      expect(text.stderr, isNot(contains('PRIVATE')));
      expect(
        await issues(0, {
          'list': [
            {'label': 'ok', 'summary': null, 'author': null},
          ],
          'item': null,
        }, inner: true),
        isEmpty,
      );
    });

    test('follows concrete union cases, skips unrelated branches and checks the decoder discriminator once', () async {
      project(
        'app',
        'query Read { lookup { __typename ... on Book { title } ... on Author { name } } }',
      );
      final found = await issues(1, {
        'lookup': [
          {'__typename': 'Book'},
          {'__typename': 'Author', 'name': 'a'},
          <String, Object?>{},
          {'__typename': 2},
          {'__typename': 'FutureType'},
        ],
      });
      expect(found, [
        {'path': 'lookup[0].title', 'code': 'missingField'},
        {'path': 'lookup[2].__typename', 'code': 'missingField'},
        {'path': 'lookup[3].__typename', 'code': 'invalidTypeName'},
      ]);
    });

    test(
      'validates nested list shapes without descending into broken branches',
      () async {
        project('app', 'query Read { shelf { pages } }');
        expect(
          await issues(1, {
            'shelf': [
              {
                'pages': [
                  [null],
                  3,
                  null,
                ],
              },
              null,
              'PRIVATE',
            ],
          }),
          [
            {'path': 'shelf[0].pages[0][0]', 'code': 'unexpectedNull'},
            {'path': 'shelf[0].pages[1]', 'code': 'expectedList'},
            {'path': 'shelf[0].pages[2]', 'code': 'unexpectedNull'},
            {'path': 'shelf[1]', 'code': 'unexpectedNull'},
            {'path': 'shelf[2]', 'code': 'expectedObject'},
          ],
        );
      },
    );

    test('checks declared times through aliases and nullable lists without importing codecs', () async {
      project(
        'app',
        'query Read { times: slots }',
        schema: 'scalar Clock type Query { slots: [Clock]! }',
      );
      file('app.fetch_quest.yaml')
          .writeAsStringSync('scalars: types.yaml\n', mode: FileMode.append);
      file('types.yaml').writeAsStringSync('''
scalars:
  Clock:
    type: CustomClock
    import: missing.dart
    fromJsonFunctionName: readClock
    toJsonFunctionName: writeClock
    wireFormat: HH:mm
''');
      final data = {
        'times': ['00:00', null, '23:59', '24:01', '12:60', 'PRIVATE', 12],
      };
      expect(await issues(0, data), isEmpty);
      final result = await report(1, [...args, '--check-wire-formats']);
      expect(result['issues'], [
        {'path': 'times[3]', 'code': 'invalidTimeHour'},
        {'path': 'times[4]', 'code': 'invalidTimeMinute'},
        {'path': 'times[5]', 'code': 'invalidTimeFormat'},
        {'path': 'times[6]', 'code': 'invalidTimeFormat'},
      ]);
      final plain = await cli(dir, [...args, '--check-wire-formats']);
      expect(plain.stderr, contains('times[3]  invalidTimeHour'));
      expect(plain.stderr, isNot(contains('24:01')));
    });

    test(
      'checks repeated stream payloads with the same compiled project',
      () async {
        project(
          'app',
          'subscription Read { changed { title summary author { name } } }',
        );
        final source = await FetchQuestProject.load(
          'app.fetch_quest.yaml',
          read: (path) => file(path).readAsString(),
          find: (_) => Stream.value("app.graphql"),
        );
        final model = source.inspect();
        expect(model.operations, ['Read']);
        expect(
          model.checkFixture('Read', {
            'changed': {'title': 'x'},
          }),
          [
            (path: 'changed.summary', code: 'missingField'),
            (path: 'changed.author', code: 'missingField'),
          ],
        );
        expect(
          model.checkFixture('Read', {
            'changed': {'title': 'x', 'summary': null, 'author': null},
          }),
          isEmpty,
        );
        expect(() => model.checkFixture('unknown', {}), throwsArgumentError);
      },
    );

    test('rejects bad input without exposing content or interpreting an envelope as data', () async {
      project('app', _read);
      expect((await report(2, args))['error'], 'unreadableFixture');
      for (final bad in [
        '{"PRIVATE":',
        '{"data":null}',
        '[]',
        '{"shelf":[]}',
      ]) {
        file('reply.json').writeAsStringSync(bad);
        expect((await report(2, args))['error'], 'invalidFixture');
      }
      expect(
        (await report(2, [
          for (final a in args) a == 'Read' ? 'PRIVATE' : a,
        ]))['error'],
        'unknownOperation',
      );
      expect(
        (await cli(dir, ['check-fixture', '--operation', 'Q'])).exitCode,
        64,
      );
    });
  });
}
