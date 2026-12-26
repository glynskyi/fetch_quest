import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _schema = '''
scalar Json
scalar Instant
scalar Bytes
scalar Labels
scalar Handle
enum Status { NEW }
input Filter { and: [Filter!] status: Status since: Instant raw: Json }
interface Node { id: ID! }
type Book implements Node {
  id: ID!
  at: Instant!
  cover: Bytes
  labels: Labels
  handle: Handle!
  raw: Json
  grid: [[Int]]
  status: Status
}
type Author implements Node { id: ID! name: String! }
union Hit = Book | Author
type Query { hits(filter: Filter, limit: Int! = 3): [Hit]! book: Book! node: Node! }
type Mutation { save(filter: Filter!): Book! }
''';

// The last five operations use names that the shared base class or its
// comparison could clash with.
const _document = r'''
query Read($filter: Filter, $limit: Int! = 3) {
  hits(filter: $filter, limit: $limit) {
    ... on Book { ...Card at cover labels raw grid status }
    ... on Author { name }
  }
}
mutation Save($filter: Filter!) { save(filter: $filter) { ...Card } }
query Handles { book { handle } }
query Names { book { _values: id hashCode: id List: id T: id } }
query deepEquals { node { ...NodeId } }
query _Model { node { ...NodeId } }
query T { book { at grid } }
query R { book { labels } }
fragment Card on Book { id }
fragment NodeId on Node { id }
''';

const _scalars = {
  'Instant': ScalarMapping(
    type: 'DateTime',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readDate',
    toJsonFunctionName: 'writeDate',
  ),
  'Bytes': ScalarMapping(
    type: 'Uint8List',
    typeImport: 'dart:typed_data',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readBytes',
    toJsonFunctionName: 'writeBytes',
  ),
  'Labels': ScalarMapping(
    type: 'Labels',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readLabels',
    toJsonFunctionName: 'writeLabels',
  ),
  'Handle': ScalarMapping(
    type: 'Handle',
    import: 'codecs.dart',
    fromJsonFunctionName: 'readHandle',
    toJsonFunctionName: 'writeHandle',
  ),
};

void main() {
  test('generated models compare by content', () async {
    final workspace = Directory.systemTemp.createTempSync('fq_equality-');
    addTearDown(() => workspace.deleteSync(recursive: true));
    File file(String name) => File(p.join(workspace.path, name));
    // Keep the analyzer and VM on the same package graph, without pub get.
    final config = File('.dart_tool/package_config.json');
    final json = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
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
        .writeAsStringSync(File('analysis_options.yaml').readAsStringSync());
    file('models.dart').writeAsStringSync(
      generate(
        schema: _schema,
        document: _document,
        scalars: _scalars,
        unknownEnums: UnknownEnumPolicy.preserve,
      ),
    );
    file('codecs.dart').writeAsStringSync(_codecs);
    file('main.dart').writeAsStringSync(_runner);
    final results = await Future.wait([
      for (final args in [
        ['analyze', '--fatal-infos', '.'],
        ['--enable-asserts', 'main.dart'],
      ])
        Process.run(
          Platform.resolvedExecutable,
          args,
          workingDirectory: workspace.path,
        ),
    ]);
    for (final result in results) {
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }
  });
}

const _codecs = '''
import 'dart:convert';
import 'dart:typed_data';

DateTime readDate(String text) => DateTime.parse(text);
String writeDate(DateTime value) => value.toIso8601String();
Uint8List readBytes(String text) => base64Decode(text);
String writeBytes(Uint8List bytes) => base64Encode(bytes);
extension type const Labels(Map<String, Object?> json) {}
Labels readLabels(Map<String, Object?> json) => Labels(json);
Map<String, Object?> writeLabels(Labels labels) => labels.json;
final class const Handle(final String value);
Handle readHandle(String value) => Handle(value);
String writeHandle(Handle handle) => handle.value;
''';

const _runner = r'''
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart' as fq;

import 'models.dart';

typedef Json = Map<String, Object?>;

const book = {
  '__typename': 'Book',
  'id': '1',
  'at': '2040-01-01T00:00:00Z',
  'cover': 'AQI=',
  'labels': {'a': [1]},
  'raw': {'b': [1, {'c': null}]},
  'grid': [[1, null], null],
  'status': 'NEW',
};

// Decode fresh JSON each time so that no list or map is shared.
Json copy(Json value) => jsonDecode(jsonEncode(value)) as Json;
ReadData read(Json hit) => const Read().decode(copy({'hits': [hit, null]}));

void same(Object a, Object b) {
  assert(!identical(a, b));
  assert(a == b && b == a && a.hashCode == b.hashCode, '$a');
}

// A test double needs just the selected fields.
final class FakeCard implements FragmentCard {
  @override
  String get id => '1';
}

Read search(String since, {Object? raw = const {'x': [1]}}) => Read(
  filter: fq.Optional.value(
    Filter(
      and: fq.Optional.value([
        Filter(since: fq.Optional.value(DateTime.parse(since))),
      ]),
      raw: fq.Optional.value(copy({'raw': raw})['raw']),
    ),
  ),
);

void main() {
  final data = read(book);
  same(data, read(book));
  for (final MapEntry(:key, :value) in const {
    'id': '2',
    'at': '2041-01-01T00:00:00Z',
    'cover': 'AQM=',
    'labels': {'a': [2]},
    'raw': {'b': [1, {'d': null}]},
    'grid': [[1, null], <int>[]],
    'status': 'FUTURE',
  }.entries) {
    assert(data != read({...book, key: value}), key);
    // The first two fields cannot be null.
    if (key != 'id' && key != 'at') {
      assert(data != read({...book, key: null}), key);
    }
  }

  // A codec type without its own == makes separately decoded results differ.
  final handles = const Handles().decode({'book': {'handle': 'a'}});
  assert(handles == handles);
  assert(handles != const Handles().decode({'book': {'handle': 'a'}}));

  same(search('2040-01-01T00:00:00Z'), search('2040-01-01T00:00:00Z'));
  assert(search('2040-01-01T00:00:00Z') != search('2041-01-01T00:00:00Z'));
  assert(
    search('2040-01-01T00:00:00Z') != search('2040-01-01T00:00:00Z', raw: 1),
  );
  assert(const Read(limit: fq.Optional.value(3)) != const Read());

  // Dart infers these list types from the supertypes the models share.
  final hit = data.hits.first! as ReadDataHitsBook;
  final saved = const Save(filter: Filter()).decode({'save': {'id': '1'}}).save;
  final hits = [hit, const ReadDataHitsAuthor(name: 'Ada')];
  final List<ReadDataHits> inferredHits = hits;
  final cards = [hit, saved];
  final List<FragmentCard> inferredCards = cards;
  assert(inferredHits.length + inferredCards.length == 4);
  assert(inferredCards.every((card) => card.id == FakeCard().id));
  // Models of different selections differ even if a fragment reads the same.
  assert(cards.first != cards.last);

  const names = ['_values', 'hashCode', 'List', 'T'];
  NamesData clash(String changed) => const Names().decode({
    'book': {for (final name in names) name: name == changed ? '2' : '1'},
  });
  same(clash(''), clash(''));
  for (final name in names) {
    assert(clash(name) != clash(''), name);
  }
  final node = {'node': {'__typename': 'Future', 'id': '1'}};
  same(const deepEquals().decode(node), const deepEquals().decode(copy(node)));
  same(const gql_Model().decode(node), const gql_Model().decode(copy(node)));
}
''';
