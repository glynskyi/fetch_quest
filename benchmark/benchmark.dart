import 'dart:io';

import 'package:fetch_quest/generator.dart';
import 'package:fetch_quest/src/compiler/compiler.dart';
import 'package:fetch_quest/src/compiler/emitter.dart';

import '../example/books.g.dart';

const _warmupBatches = 3;
const _measuredBatches = 9;
const _operationsPerKind = 16;
const _authorsPerBook = 8;

void main() {
  final schema = File.fromUri(
    Platform.script.resolve('../example/schema.graphql'),
  ).readAsStringSync();
  stdout.writeln('Dart ${Platform.version}');
  stdout.writeln(
    '$_warmupBatches warmup batches, $_measuredBatches timed batches',
  );
  _measureCompiler('Books', schema, _documents());
  _measureCompiler(
    'Catalog',
    '$schema\n$_catalogExtensions',
    _catalogDocuments(),
  );
  _measureDecoding();
  _measureWideInputs();
}

void _measureWideInputs() {
  final optional = [for (var i = 0; i < 100; i++) 'option$i: Int'].join(' ');
  final schema =
      '''
    input Filter { $optional id: ID! }
    type Query { find($optional filter: Filter!): String }
  ''';
  final documents = {
    'queries.graphql': [
      for (var op = 0; op < 32; op++)
        [
          'query Find$op {',
          for (var i = 0; i < 4; i++)
            'a$i: find(option$i: $op, filter: { option$op: $i, id: "$op" })',
          '}',
        ].join(' '),
    ].join('\n'),
  };
  stdout.writeln('\nWide inputs: 32 operations with four selections each');
  _measure(
    'Validate documents',
    iterations: 20,
    expected: 1,
    run: () {
      validateSources(schema: schema, documents: documents);
      return 1;
    },
  );
}

void _measureCompiler(
  String label,
  String schema,
  Map<String, String> documents,
) {
  // Keep parsing, validation and wire document printing out of the emit timer.
  final program = compile(schema, 'schema.graphql', documents);
  final source = generateSources(schema: schema, documents: documents);
  if (program.operations.length != _operationsPerKind * 2 ||
      program.operations.any(
        (op) => !source.contains('final class const ${op.name}('),
      )) {
    throw StateError('$label is missing benchmark operations.');
  }
  if (emitDart(program) != source) {
    throw StateError('$label emitted different source across compilations.');
  }
  final sourceChecksum = source.codeUnits.fold(
    0,
    (checksum, unit) => (checksum * 31 + unit) & 0x7fffffff,
  );
  stdout.writeln(
    '\n$label: ${program.operations.length} operations across ${documents.length} files, '
    '${source.length} generated code units, source checksum $sourceChecksum',
  );

  _measure(
    'Validate documents',
    iterations: 20,
    expected: 1,
    run: () {
      validateSources(schema: schema, documents: documents);
      return 1;
    },
  );
  _measure(
    'Generate Dart source (end to end)',
    iterations: 20,
    expected: source.length,
    run: () => generateSources(schema: schema, documents: documents).length,
  );
  _measure(
    'Emit Dart source (precompiled)',
    iterations: 20,
    expected: source.length,
    run: () => emitDart(program).length,
  );
}

void _measureDecoding() {
  const operation = GetBook(id: '1');
  final response = <String, Object?>{
    'book': <String, Object?>{
      'id': '1',
      'label': 'Dart Handbook',
      'subtitle': null,
      'status': 'PUBLISHED',
      'authors': [
        for (var index = 0; index < _authorsPerBook; index++)
          <String, Object?>{'name': 'Author $index'},
      ],
    },
  };
  stdout.writeln('\nRuntime');
  _measure(
    'Decode book data',
    iterations: 20000,
    expected: 31,
    run: () {
      final book = operation.decode(response).book!;
      return book.id.length +
          book.label.length +
          (book.subtitle?.length ?? 0) +
          book.status.index +
          book.authors.last.name.length +
          book.authors.length;
    },
  );
}

Map<String, String> _documents() => {
  'queries.graphql': [
    for (var index = 0; index < _operationsPerKind; index++)
      '''
query GetBook$index(\$id: ID!) {
  book(id: \$id) {
    ...BookSummary
    authors { name }
  }
}
''',
  ].join('\n'),
  'mutations.graphql': [
    for (var index = 0; index < _operationsPerKind; index++)
      '''
mutation EditBook$index(\$id: ID!, \$patch: BookPatch!) {
  editBook(id: \$id, patch: \$patch) { ...BookSummary }
}
''',
  ].join('\n'),
  'fragments.graphql': '''
fragment BookSummary on Book {
  id
  label: title
  subtitle
  status
}
''',
};

const _catalogExtensions = '''
interface Node { id: ID! }
extend type Book implements Node { pages: Int! }
extend type Author implements Node { id: ID! }
union SearchHit = Book | Author
extend type Query { search(term: String!): [SearchHit!]! }
type Subscription { updated(id: ID!): Node! }
''';

Map<String, String> _catalogDocuments() => {
  'queries.graphql': [
    for (var index = 0; index < _operationsPerKind; index++)
      '''
query Search$index(\$term: String!, \$details: Boolean = true) {
  search(term: \$term) { ...CatalogCard }
}
''',
  ].join('\n'),
  'subscriptions.graphql': [
    for (var index = 0; index < _operationsPerKind; index++)
      '''
subscription WatchEntry$index(\$id: ID!, \$details: Boolean!) {
  updated(id: \$id) {
    ...CatalogCard
    ... on Book { authors @skip(if: \$details) { name } }
  }
}
''',
  ].join('\n'),
  'fragments.graphql': r'''
fragment CatalogCard on Node {
  id
  ... on Author { label: name }
  ... on Book {
    label: title
    ...BookDetails @include(if: $details)
  }
}
fragment BookDetails on Book {
  status
  pages
  authors { id name }
}
''',
};

void _measure(
  String label, {
  required int iterations,
  required int expected,
  required int Function() run,
}) {
  final samples = <double>[];
  for (var batch = 0; batch < _warmupBatches + _measuredBatches; batch++) {
    var checksum = 0;
    final stopwatch = Stopwatch()..start();
    for (var iteration = 0; iteration < iterations; iteration++) {
      checksum += run();
    }
    stopwatch.stop();
    if (checksum != expected * iterations) {
      throw StateError(
        '$label produced an unexpected batch checksum $checksum.',
      );
    }
    if (batch >= _warmupBatches) {
      samples.add(
        stopwatch.elapsedTicks / stopwatch.frequency * 1e6 / iterations,
      );
    }
  }

  samples.sort();
  final median = samples[samples.length ~/ 2];
  stdout.writeln(
    '$label: ${median.toStringAsFixed(2)} µs per iteration '
    '(${samples.first.toStringAsFixed(2)}–${samples.last.toStringAsFixed(2)}, '
    '$iterations iterations per batch, checksum ${expected * iterations})',
  );
}
