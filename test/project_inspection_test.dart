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
