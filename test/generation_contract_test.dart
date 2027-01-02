import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
  type Query { main: String book: Book nodes: [[Node]] }
  interface Node { title: String }
  type Book implements Node { title: String edition: Int status: State }
  enum State { READY }
''';

const _names = r'''
  query main { main }
  query main2 { class: main class2: main }
  query ReadData { main }
  fragment Fields on Book { caption: title }
''';

const _selection = r'''
  query Read($more: Boolean!) {
    book {
      ...Fields
      caption: title @include(if: $more)
      state: status @skip(if: false)
    }
    book @include(if: $more) { edition }
    nodes {
      label: title
      ... on Book { edition }
    }
  }
  query Guard($more: Boolean!) {
    book @include(if: $more) { title }
  }
''';

void main() {
  test('renaming files and regrouping operations preserve generated Dart', () {
    for (final policy in UnknownEnumPolicy.values) {
      final original = generateSources(
        schema: _schema,
        unknownEnums: policy,
        documents: {'a.gql': _names, 'b.gql': _selection},
      );
      expect(
        generate(
          schema: _schema,
          unknownEnums: policy,
          document: '$_selection\n$_names',
        ),
        original,
      );
    }
  });

  test(
    'consumers compile in both enum modes and enforce selection presence',
    () async {
      final dir = Directory.systemTemp.createTempSync('fq_contract-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File file(String name) => File(p.join(dir.path, name));
      final config = File('.dart_tool/package_config.json');
      final json =
          jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
      for (final package
          in (json['packages'] as List).cast<Map<String, dynamic>>()) {
        package['rootUri'] = config.absolute.uri
            .resolve(package['rootUri'] as String)
            .toString();
      }
      file('.dart_tool/package_config.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));
      file('analysis_options.yaml')
          .writeAsStringSync('include: package:lints/recommended.yaml\n');
      for (final policy in UnknownEnumPolicy.values) {
        final prefix = policy.name;
        void emit(String name, String schema, String document) {
          file('${prefix}_$name.dart').writeAsStringSync(
            generate(schema: schema, unknownEnums: policy, document: document),
          );
        }

        emit('ops', _schema, '$_selection\n$_names');
        emit(
          'enum',
          'enum main { OPEN } type Query { main: main }',
          'query State { main }',
        );
        emit(
          'input',
          'input main { main: ID! } type Query { book(by: main!): String }',
          r'query Lookup($by: main!) { book(by: $by) }',
        );
        file('$prefix.dart')
            .writeAsStringSync(_runner.replaceAll('PREFIX', prefix));
      }
      for (final args in [
        ['analyze', '--fatal-infos', '.'],
        for (final policy in UnknownEnumPolicy.values)
          ['--enable-asserts', '${policy.name}.dart'],
      ]) {
        final result = await Process.run(
          Platform.resolvedExecutable,
          args,
          workingDirectory: dir.path,
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      }
    },
  );
}

const _runner = r'''
import 'package:fetch_quest/fetch_quest.dart' as fq;
import 'PREFIX_enum.dart' as status;
import 'PREFIX_input.dart' as input;
import 'PREFIX_ops.dart';

void missing(String key, void Function() run) {
  try {
    run();
    throw StateError('Accepted missing "$key"');
  } on FormatException catch (error) {
    assert(error.message.contains('"$key"'));
  }
}

void main() {
  // A real main2 takes precedence over a suffix chosen by the allocator.
  const op = main3();
  assert(op.operationName == 'main');
  assert(op.document == 'query main { main }');
  assert(op.decode({'main': 'ok'}).main == 'ok');
  assert(const main2().decode({'class': 'x', 'class2': null}).class3 == 'x');
  assert(const status.State().decode({'main': 'OPEN'}).main == status.main2.OPEN);
  const lookup = input.Lookup(by: input.main2(main: '42'));
  assert((lookup.variables['by']! as Map<String, Object?>)['main'] == '42');
  assert(lookup.document == r'query Lookup($by: main!) { book(by: $by) }');

  const read = Read(more: false);
  const book = {'caption': null, 'state': 'READY'};
  const node = {'__typename': 'Book', 'label': null, 'edition': 1};
  const data = {
    'book': book,
    'nodes': [[node, null], null],
  };
  final ReadData2 result = read.decode(data);
  final FragmentFields fields = result.book!;
  assert(fields.caption == null && result.book!.edition == null);
  assert(result.book!.state == State.READY);
  final nodes = result.nodes!;
  assert(nodes.first!.first!.label == null && nodes.last == null);
  assert(nodes.first!.last == null);
  try {
    nodes.first![0] = null;
    throw StateError('Mutable nested list');
  } on UnsupportedError {
    assert(nodes.first!.first != null);
  }
  assert(read.decode({'book': null, 'nodes': null}).book == null);
  missing('book', () => read.decode({'nodes': null}));
  missing('caption', () => read.decode({'book': {'title': null}, 'nodes': null}));
  missing('state', () => read.decode({'book': {'caption': null}, 'nodes': null}));
  missing('nodes', () => read.decode({'book': book}));
  try {
    read.decode({
      'book': book,
      'nodes': [null, [node, null, {'__typename': 'Book', 'edition': 1}]],
    });
    throw StateError('Accepted sparse data');
  } on fq.ResponseDecodingException catch (error) {
    assert(error.missing && error.fieldPath == 'nodes[1][2].label');
    assert(error.path[1] == 1 && error.path[2] == 2);
  }
  const guard = Guard(more: false);
  assert(guard.decode({}).book == null);
  missing('title', () => const Guard(more: true).decode({'book': <String, Object?>{}}));

  // A future implementation still needs common fields. Selections from
  // a concrete fragment apply only to that case.
  ReadData2 withNode(Map<String, Object?> entry) => read.decode({
    'book': null,
    'nodes': [[entry]],
  });
  missing('edition', () => withNode({'__typename': 'Book', 'label': 'x'}));
  missing('label', () => withNode({'__typename': 'Movie'}));
  final future = withNode({'__typename': 'Movie', 'label': null});
  assert(future.nodes!.first!.first!.gqlTypeName == 'Movie');
}
''';
