import 'dart:io';

import 'package:fetch_quest/generator.dart';

import '../example/books.g.dart';

const _warmupBatches = 3;
const _measuredBatches = 9;
const _operationsPerKind = 16;
const _authorsPerBook = 8;

void main() {
  final schema = File.fromUri(
    Platform.script.resolve('../example/schema.graphql'),
  ).readAsStringSync();
  final documents = _documents();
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
  final source = generateSources(schema: schema, documents: documents);
  if (!source.contains('final class const GetBook15(') ||
      !source.contains('final class const EditBook15(')) {
    throw StateError('Generated source is missing benchmark operations.');
  }
  final sourceChecksum = source.codeUnits.fold(
    0,
    (checksum, unit) => (checksum * 31 + unit) & 0x7fffffff,
  );
  stdout.writeln('Dart ${Platform.version}');
  stdout.writeln(
    '${_operationsPerKind * 2} operations across ${documents.length} files, '
    '${source.length} generated code units, source checksum $sourceChecksum',
  );
  stdout.writeln(
    '$_warmupBatches warmup batches, $_measuredBatches timed batches',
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
    'Generate Dart source',
    iterations: 20,
    expected: source.length,
    run: () => generateSources(schema: schema, documents: documents).length,
  );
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
