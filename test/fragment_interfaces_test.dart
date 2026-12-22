import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
type Query { book: Book! node: Node! }
type Mutation { save: Book! }
interface Node { id: ID! }
type Book implements Node {
  id: ID!
  title: String!
  authors: [Author]!
  status: Status!
  related: Node
}
enum Status { DRAFT LIVE }
type Author implements Node { id: ID! name: String! }
''';

const _documents = {
  'fragments.graphql': r'''
fragment Identity on Node { id }
fragment TypeField on Node { __typename }
fragment AuthorFields on Author { display: name }
fragment BookFields on Book {
  ...Identity
  label: title
  status
  authors { ...AuthorFields }
  related { ...Identity ... on Book { title } }
}
fragment Details on Book {
  ...BookFields
  authors { id }
}
fragment Optional on Book { title @include(if: $show) }
fragment MaybeId on Node { class: id @include(if: $show) }
fragment Clashes on Book {
  class: title
  _x: id
  fromJson: id
  rawData: id
  Status: id
}
''',
  'read.graphql': r'''
query Read($show: Boolean!) {
  book { ...Details ...BookFields ...Optional ...Clashes class2: id gql_x: id }
  node { ...Identity ...BookFields ReadDataNodeBookAuthors: id }
}
query Guard($show: Boolean!) {
  book { ...BookFields @include(if: $show) }
  node { ... @skip(if: $show) { ...Identity } }
}
query FragmentClashes { book { ...Clashes } }
query GuardedType($details: Boolean!) {
  node { _fqType0: id ...TypeField @include(if: $details) }
}
query Mixed($show: Boolean!) {
  node { ...MaybeId ... on Book { class: id } class2: id }
}
''',
  'write.graphql': '''
mutation Write { save { ...BookFields @skip(if: false) ...Clashes } }
''',
};

void main() {
  test(
    'a typed mapper handles queries, mutations and concrete cases',
    () async {
      final source = generateSources(schema: _schema, documents: _documents);
      expect(
        generateSources(
          schema: _schema,
          documents: {
            for (final name in _documents.keys.toList().reversed)
              name: _documents[name]!,
          },
        ),
        source,
      );

      final workspace = Directory.systemTemp.createTempSync('fq_fragments-');
      addTearDown(() => workspace.deleteSync(recursive: true));
      // Keep the analyzer and VM on the same package graph, without pub get.
      final config = File('.dart_tool/package_config.json');
      final json =
          jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
      for (final package
          in (json['packages'] as List).cast<Map<String, dynamic>>()) {
        package['rootUri'] = config.absolute.uri
            .resolve(package['rootUri'] as String)
            .toString();
      }
      File(p.join(workspace.path, '.dart_tool', 'package_config.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));
      File(p.join(workspace.path, 'analysis_options.yaml'))
          .writeAsStringSync(File('analysis_options.yaml').readAsStringSync());
      File(p.join(workspace.path, 'models.dart')).writeAsStringSync(source);
      File(p.join(workspace.path, 'main.dart')).writeAsStringSync(_runner);
      for (final args in [
        ['analyze', '--fatal-infos', '.'],
        ['--enable-asserts', 'main.dart'],
      ]) {
        final result = await Process.run(
          Platform.resolvedExecutable,
          args,
          workingDirectory: workspace.path,
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      }
    },
  );

  test('diamond spreads share one contract per definition', () {
    final source = generate(
      schema: _schema,
      document: """
query Read { book { ...Left ...Right } }
fragment Left on Book { ...Common }
fragment Right on Book { ...Common }
fragment Common on Book { id }
""",
    );
    expect(
      'abstract interface class FragmentCommon() '.allMatches(source),
      hasLength(1),
    );
    expect(
      source,
      contains('implements FragmentLeft, FragmentCommon, FragmentRight {'),
    );
  });

  test('cached fragment costs are independent of operation order', () {
    // 99 wrappers cost 99,099 selections. Common adds 1,000 more, even
    // when cached from the first operation. Neither alone exceeds the limit.
    final fields = [for (var i = 0; i < 1000; i++) 'id$i: id'].join(' ');
    final wrappers = [for (var i = 0; i < 99; i++) '...Wrap$i'].join(' ');
    final definitions = [
      'fragment Common on Book { $fields }',
      for (var i = 0; i < 99; i++) 'fragment Wrap$i on Book { ...Common }',
    ].join(' ');
    const first = 'query First { book { ...Common } }';
    final second = 'query Second { book { $wrappers } }';
    final tooLarge = throwsA(
      isA<FormatException>().having(
        (e) => e.message,
        'limit',
        contains('expanded selections'),
      ),
    );
    for (final order in ['$first $second', '$second $first']) {
      final document = '$order $definitions';
      expect(() => validate(schema: _schema, document: document), tooLarge);
      expect(() => generate(schema: _schema, document: document), tooLarge);
    }
  });

  test('type-specific leaves stay off a common abstract interface', () {
    final source = generate(
      schema: _schema,
      document: """
query Search { node { ...Details ...Specific } }
fragment Details on Node { id ... on Book { title } }
fragment Specific on Node { ... on Author { name } }
""",
    );
    expect(
      source,
      contains('sealed class SearchDataNode implements FragmentDetails'),
    );
    expect(
      source,
      contains(
        'abstract interface class FragmentDetails() {\n  String get id;\n}',
      ),
    );
    expect(source, isNot(contains('FragmentSpecific')));
  });

  test('merged guarded children do not promise missing non-null fields', () {
    final source = generate(
      schema: _schema,
      document: r'''
query More($show: Boolean!) { book { ...Maybe authors { id } } }
fragment Maybe on Book { authors @include(if: $show) { name } }
''',
    );
    expect(source, contains('abstract interface class FragmentMaybe() {'));
    expect(source, isNot(contains('implements FragmentMaybe')));
    expect(source, contains('required final String? name'));
  });
}

const _runner = r'''
import 'models.dart';

String identity(FragmentIdentity node) => node.id;
String author(FragmentAuthorFields value) => value.display;
String byline(FragmentBookFieldsAuthors? value) => value == null ? '-' : author(value);

String mapBook(FragmentBookFields book) =>
    '${identity(book)} ${book.label} ${book.authors.map(byline).join(",")} '
    '${book.status.value} ${book.related?.id}';

String collision(FragmentClashes2 value) =>
    '${value.class3}${value.gql_x2}${value.fromJson2}${value.rawData2}${value.Status2}';

void main() {
  for (final details in [true, false]) {
    final op = GuardedType(details: details);
    assert(op.document.contains('_fqType1: __typename'));
    for (final name in ['Book', 'Future']) {
      final node = op.decode({
        'node': {
          '_fqType0': '1',
          '_fqType1': name,
          if (details) '__typename': name,
        },
      }).node;
      assert(node.gqlTypeName == name);
      assert(node.gql__typename == (details ? name : null));
    }
  }
  const book = {
    '__typename': 'Book',
    'ReadDataNodeBookAuthors': '1',
    'id': '1',
    'label': 'Guide',
    'authors': [{'display': 'Ada', 'id': '2'}, null],
    'status': 'LIVE',
    'related': {'__typename': 'Future', 'id': '3'},
    'class': 'a', '_x': 'b', 'fromJson': 'c', 'rawData': 'd', 'Status': 'e',
    'class2': 'f', 'gql_x': 'g',
  };
  final read = const Read(show2: false).decode({'book': book, 'node': book});
  final saved = const Write().decode({'save': book}).save;
  const expected = '1 Guide Ada,- LIVE 3';
  final FragmentDetails details = read.book;
  assert(mapBook(details) == expected);
  assert(mapBook(saved) == expected);
  assert(mapBook(read.node as ReadDataNodeBook) == expected);
  assert(identity(read.node) == '1');
  assert(read.node.ReadDataNodeBookAuthors == '1');
  assert(identity(saved.related!) == '3');
  assert(collision(read.book) == 'abcde');
  assert(collision(saved) == 'abcde');
  assert(read.book.class2 == 'f' && read.book.gql_x == 'g');
  final FragmentOptional optional = read.book;
  assert(optional.title == null);
  final guard = const Guard(show2: false).decode({
    'book': <String, Object?>{},
    'node': {'__typename': 'Future'},
  });
  assert(guard.book.label == null && guard.node.id == null);
  final Object absent = guard.book;
  final Object unknown = guard.node;
  assert(absent is! FragmentBookFields && unknown is! FragmentIdentity);

  // Only Book has an unconditional occurrence of the reserved alias.
  const mixed = Mixed(show2: false);
  final selected = mixed.decode({'node': book}).node as MixedDataNodeBook;
  final String requiredId = selected.class3;
  assert(requiredId == 'a' && selected.class2 == 'f');
  final other = mixed.decode({
    'node': {'__typename': 'Author', 'class2': 'b'},
  }).node as MixedDataNodeAuthor;
  assert(other.class3 == null && other.class2 == 'b');
}
''';
