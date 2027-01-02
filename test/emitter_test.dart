import 'dart:io';

import 'package:fetch_quest/src/compiler/emitter.dart';
import 'package:fetch_quest/src/compiler/model.dart';
import 'package:gql/ast.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test(
    'emits deterministic, executable Dart with GraphQL wire semantics',
    () async {
      final workspace = Directory.systemTemp.createTempSync(
        'fetch_quest_emitter-',
      );
      addTearDown(() => workspace.deleteSync(recursive: true));

      final source = emitDart(_program);
      expect(emitDart(_program), source);
      File(p.join(workspace.path, 'generated.dart')).writeAsStringSync(source);
      File(p.join(workspace.path, 'document.graphql'))
          .writeAsStringSync(_document);
      final runner = File(p.join(workspace.path, 'runner.dart'))
        ..writeAsStringSync(_runner);

      final result = await Process.run(Platform.resolvedExecutable, [
        '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
        '--enable-asserts',
        runner.path,
      ], workingDirectory: workspace.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    },
  );
}

const _document = r'''
query GetHero($id: ID!, $filter: HeroFilter, $limit: Int! = 3) {
  choice: hero(id: $id, note: "Quote \" and \\ and $ interpolation ${value}") {
    __typename
  }
}
''';

const _id = NamedTypeNode(name: NameNode(value: 'ID'), isNonNull: true);
const _int = NamedTypeNode(name: NameNode(value: 'Int'), isNonNull: true);
const _string = NamedTypeNode(name: NameNode(value: 'String'), isNonNull: true);
const _float = NamedTypeNode(name: NameNode(value: 'Float'));
const _filter = NamedTypeNode(name: NameNode(value: 'toJson'));
const _enum = NamedTypeNode(name: NameNode(value: 'item'));
const _publication = NamedTypeNode(name: NameNode(value: 'values'));
const _metadata = NamedTypeNode(name: NameNode(value: 'Metadata'));
const _enumList = ListTypeNode(type: _enum, isNonNull: true);
const _enumMatrix = ListTypeNode(type: _enumList, isNonNull: false);

const _program = Program(
  [
    OperationModel(
      'GetHero',
      _document,
      [
        (name: 'id', type: _id, defaultValue: null),
        (name: 'filter', type: _filter, defaultValue: null),
        (name: 'limit', type: _int, defaultValue: IntValueNode(value: '3')),
        (name: 'class', type: _string, defaultValue: null),
        (name: 'class2', type: _string, defaultValue: null),
        (name: 'variables', type: _metadata, defaultValue: null),
      ],
      [
        FieldModel(
          'choice',
          ListTypeNode(
            type: ListTypeNode(
              type: NamedTypeNode(name: NameNode(value: 'Hero')),
              isNonNull: true,
            ),
            isNonNull: false,
          ),
          [
            FieldModel('__typename', _string, []),
            FieldModel('fromJson', _float, []),
            FieldModel('episodes', _enumMatrix, []),
            FieldModel('metadata', _metadata, []),
            FieldModel('publication', _publication, []),
          ],
        ),
      ],
    ),
    OperationModel('decode', 'query decode { count }', [], [
      FieldModel('count', _int, []),
    ]),
  ],
  {
    'item': ['LATER', 'index'],
    'values': ['PUBLIC'],
  },
  {
    'toJson': [
      (name: 'episodes', type: _enumMatrix, defaultValue: null),
      (name: 'nested', type: _filter, defaultValue: null),
      (name: 'toJson', type: _int, defaultValue: null),
      (name: 'value', type: _metadata, defaultValue: null),
    ],
  },
);

const _runner = r'''
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart' as fq;

import 'generated.dart';

void main() {
  const operation = GetHero(id: '1', class3: 'x', class2: 'y');
  assert(operation.document == File('document.graphql').readAsStringSync());
  assert(operation.operationName == 'GetHero');
  assert(operation.variables.length == 3);
  assert(operation.variables['id'] == '1');
  assert(operation.variables['class'] == 'x');
  assert(operation.variables['class2'] == 'y');

  const filter = toJson2(
    toJson3: 2,
    episodes: fq.Optional.value([[item.LATER, null, item.index2]]),
    nested: fq.Optional.value(null),
    value: fq.Optional.value('metadata'),
  );
  const withValues = GetHero(
    id: '1', class3: 'x', class2: 'y', filter: fq.Optional.value(filter),
    limit: fq.Optional.value(4), variables2: fq.Optional.value(null),
  );
  assert(withValues.variables['limit'] == 4);
  assert(withValues.variables.containsKey('variables'));
  assert(withValues.variables['variables'] == null);
  assert(jsonEncode(withValues.variables['filter']) ==
      '{"episodes":[["LATER",null,"index"]],"nested":null,"toJson":2,"value":"metadata"}');

  final data = operation.decode({
    'choice': [[
      {
        '__typename': 'Hero',
        'fromJson': 2,
        'episodes': [['LATER', null, 'index']],
        'metadata': null,
        'publication': 'PUBLIC',
      },
      null,
    ]],
  });
  final hero = data.choice!.single.first!;
  assert(hero.gql__typename == 'Hero');
  assert(hero.fromJson2 == 2.0);
  assert(hero.episodes!.single.last == item.index2);
  assert(hero.episodes!.single[1] == null);
  assert(hero.metadata == null);
  assert(hero.publication == values2.PUBLIC);
  assert(data.choice!.single.last == null);
  assert(operation.decode({'choice': null}).choice == null);
  assert(const decode2().operationName == 'decode');
  assert(const decode2().decode({'count': 9}).count == 9);
}
''';
