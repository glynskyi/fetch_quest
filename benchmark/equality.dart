import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import '../example/books.g.dart';
import 'measure.dart';

const _books = 512;
const _authors = 16;
const _iterations = 32;

// Decode a fresh batch for every operand. Only the very last author can
// differ, so a failed comparison also has to visit the entire nested list.
GraphQLResult<List<GetBookData>> _batch({bool changed = false}) {
  final books = <GetBookData>[];
  for (var i = 0; i < _books; i++) {
    final query = GetBook(id: '$i');
    books.add(
      query.decode({
        'book': {
          'id': query.id,
          'revision': i,
          'label': 'Volume $i',
          'subtitle': null,
          'status': 'PUBLISHED',
          'authors': [
            for (var j = 0; j < _authors; j++)
              {
                'name': changed && i == _books - 1 && j == _authors - 1
                    ? 'Updated author'
                    : 'Author $i/$j',
              },
          ],
        },
      }),
    );
  }
  return GraphQLResult(data: books);
}

void main() {
  final first = _batch();
  final equal = _batch();
  final changed = _batch(changed: true);
  if (first != equal ||
      first == changed ||
      first.hashCode != equal.hashCode ||
      identical(
        first.data!.last.book!.authors.last,
        equal.data!.last.book!.authors.last,
      )) {
    throw StateError(
      'Expected independent, equal batches and one late change.',
    );
  }

  stdout.writeln('Dart ${Platform.version}');
  stdout.writeln(
    '$_books generated books × $_authors authors, '
    '$warmupBatches warmup batches, $measuredBatches timed batches',
  );
  measure(
    'Equal results',
    iterations: _iterations,
    expected: 1,
    run: () => first == equal ? 1 : 0,
  );
  measure(
    'Different last author',
    iterations: _iterations,
    expected: 1,
    run: () => first != changed ? 1 : 0,
  );
  measure(
    'Hash one result',
    iterations: _iterations,
    expected: equal.hashCode,
    run: () => first.hashCode,
  );
}
