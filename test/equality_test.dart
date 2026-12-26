import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';
import '../example/catalog.g.dart';

typedef _Json = Map<String, Object?>;

void _same(Object? a, Object? b) {
  expect(a == b, isTrue, reason: '$a == $b');
  expect(b == a, isTrue, reason: '$b == $a');
  expect(a.hashCode, b.hashCode, reason: 'hash of $a and $b');
}

void _different(Object? a, Object? b) {
  expect(a == b, isFalse, reason: '$a != $b');
  expect(b == a, isFalse, reason: '$b != $a');
}

_Json _book({
  int? revision,
  String label = 'Dune',
  Object? subtitle,
  String status = 'DRAFT',
  List<String> authors = const ['Frank', 'Brian'],
}) => {
  'book': {
    'id': '42',
    'revision': revision,
    'label': label,
    'subtitle': subtitle,
    'status': status,
    'authors': [
      for (final name in authors) {'name': name},
    ],
  },
};

GetBookData _read(_Json data) => const GetBook(id: '42').decode(data);

final class _Server implements GraphQLTransport {
  _Server(this.answers);

  final List<_Json> answers;
  int reads = 0;

  @override
  Future<_Json> send(GraphQLRequest request) async => answers[reads++];
}

void main() {
  group('deepEquals', () {
    test('custom map lookup rules do not change equality or hashes', () {
      final folded = SplayTreeMap<String, int>(
        (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
      )..['KEY'] = 1;
      final lower = {'key': 1};
      final upper = {'KEY': 1};
      _different(Optional.value(lower), Optional.value(folded));
      _same(Optional.value(upper), Optional.value(folded));

      final first = String.fromCharCodes([107, 101, 121]);
      final identity = Map<String, int>.identity()..[first] = 1;
      _same(Optional.value(identity), Optional.value(lower));
      // Multiple identity keys that compare equal cannot reuse a match.
      final duplicate = String.fromCharCodes([107, 101, 121]);
      if (!identical(first, duplicate)) {
        identity[duplicate] = 1;
        _different(
          Optional.value(identity),
          Optional.value({'key': 1, 'other': 1}),
        );
      }
    });

    test('matches lists in order and maps by key at any depth', () {
      for (final (a, b) in <(Object?, Object?)>[
        (null, null),
        (1, 1.0),
        (<String>[], const <Object?>[]),
        (
          [
            1,
            [null, 'x'],
          ],
          List<Object?>.unmodifiable([
            1,
            [null, 'x'],
          ]),
        ),
        (
          {
            'a': 1,
            'b': [
              {'c': null},
            ],
          },
          {
            'b': [
              {'c': null},
            ],
            'a': 1,
          },
        ),
        (Uint8List.fromList([1, 2]), [1, 2]),
        ([DateTime.utc(2040)], [DateTime.utc(2040)]),
      ]) {
        expect(deepEquals(a, b), isTrue, reason: '$a and $b');
        expect(deepEquals(b, a), isTrue, reason: '$b and $a');
        expect(deepHash(a), deepHash(b), reason: 'hash of $a and $b');
      }
    });

    test('tells order, length, keys, nulls and types apart', () {
      for (final (a, b) in <(Object?, Object?)>[
        (null, <Object?>[]),
        (<Object?>[], <String, Object?>{}),
        ([1, 2], [2, 1]),
        ([1], [1, 1]),
        ([null], <Object?>[]),
        (
          [
            [1],
          ],
          [
            [2],
          ],
        ),
        ({'a': null}, {'b': null}),
        ({'a': null}, <String, Object?>{}),
        ({'a': 1}, {'a': '1'}),
        ('1', 1),
        // Anything that is not a list or map keeps its own equality.
        ({1}, {1}),
      ]) {
        expect(deepEquals(a, b), isFalse, reason: '$a and $b');
        expect(deepEquals(b, a), isFalse, reason: '$b and $a');
      }
    });
  });

  test('optional values compare what they send', () {
    _same(const Optional<String>.absent(), Optional<int>.ifNotNull(null));
    _same(const Optional<String?>.value('a'), Optional.ifNotNull('a'));
    _same(Optional.value(['a', null]), Optional.value(['a', null]));
    _different(const Optional<String?>.absent(), Optional<String?>.value(null));
    _different(Optional.value(<String>[]), Optional<List<String>?>.value(null));
    _different(Optional.value(['a', 'b']), Optional.value(['b', 'a']));
    _different(Optional.value('a'), 'a');
  });

  test('operations and inputs compare their class and variables', () {
    // Build each value separately. Equal constants are identical anyway.
    EditBook edit({
      String id = '42',
      Optional<String?> subtitle = const Optional.absent(),
      List<String> tags = const ['a'],
    }) => EditBook(
      id: id,
      patch: BookPatch(subtitle: subtitle, tags: Optional.value([...tags])),
    );

    _same(edit(), edit());
    _different(edit(), edit(id: '43'));
    _different(edit(), edit(tags: ['a', 'b']));
    // An omitted field and an explicit null reach the server differently.
    _different(edit(), edit(subtitle: const Optional.value(null)));
    _different(GetBook(id: '42'), GetBookDataBookAuthors(name: '42'));
    _same(WatchCatalog(), WatchCatalog());
    _different(WatchCatalog(), Search(details: true));

    final inFlight = <Operation<Object?>, String>{
      GetBook(id: '1'): 'first',
      GetBook(id: '2'): 'second',
    };
    expect(inFlight[GetBook(id: '2')], 'second');
    expect(inFlight[GetBook(id: '3')], isNull);
  });

  test('results compare every selected field', () {
    final book = _read(_book());
    _same(book, _read(_book()));
    _same(
      book,
      GetBookData(
        book: GetBookDataBook(
          id: '42',
          revision: null,
          label: 'Dune',
          subtitle: null,
          status: Status.DRAFT,
          authors: [
            GetBookDataBookAuthors(name: 'Frank'),
            GetBookDataBookAuthors(name: 'Brian'),
          ],
        ),
      ),
    );
    for (final changed in [
      <String, Object?>{'book': null},
      _book(revision: 1),
      _book(label: 'Dune Messiah'),
      _book(subtitle: ''),
      _book(status: 'PUBLISHED'),
      _book(authors: []),
      _book(authors: ['Frank']),
      _book(authors: ['Brian', 'Frank']),
    ]) {
      _different(book, _read(changed));
    }
    expect({book, _read(_book()), _read(_book(label: 'Emma'))}, hasLength(2));
  });

  test('variants compare their type and unknown data', () {
    SearchDataSearch hit(_Json data) => SearchDataSearch.fromJson(data);
    _Json future(Object? pages) => {
      '__typename': 'Magazine',
      'issue': {'pages': pages},
    };

    _same(
      hit({'__typename': 'Book', 'title': 'Dune'}),
      SearchDataSearchBook(title: 'Dune'),
    );
    _different(
      hit({'__typename': 'Book', 'title': 'Frank'}),
      hit({'__typename': 'Author', 'name': 'Frank'}),
    );
    _same(hit(future([1, 2])), hit(future([1, 2])));
    _different(hit(future([1, 2])), hit(future([2, 1])));
    _different(hit({'__typename': 'A'}), hit({'__typename': 'B'}));

    WatchCatalogData event(String availability) => const WatchCatalog().decode({
      'updated': {
        '__typename': 'Book',
        'id': '1',
        'title': 'Dune',
        'availability': availability,
      },
    });
    _same(event('ON_SHELF'), event('ON_SHELF'));
    _same(event('ON_HOLD'), event('ON_HOLD'));
    _different(event('ON_HOLD'), event('LOST'));
  });

  test('responses compare data, errors, extensions and status', () {
    GraphQLResult<GetBookData> result({
      String label = 'Dune',
      String message = 'No subtitle',
      List<Object> path = const ['book', 'subtitle'],
      int line = 1,
      int column = 2,
      String code = 'MISSING',
      Object? cost = 1,
      int? status = 200,
    }) => GraphQLResult(
      data: _read(_book(label: label)),
      errors: [
        GraphQLError(
          message: message,
          path: path,
          locations: [GraphQLErrorLocation(line: line, column: column)],
          extensions: {'code': code},
        ),
      ],
      extensions: {
        'cost': {'actual': cost},
      },
      statusCode: status,
    );

    _same(result(), result());
    for (final changed in [
      result(label: 'Emma'),
      result(message: 'Unavailable'),
      result(path: ['book']),
      result(line: 3),
      result(column: 3),
      result(code: 'HIDDEN'),
      result(cost: 2),
      result(status: null),
      result().mapData((data) => data.book),
      GraphQLResult(data: _read(_book())),
    ]) {
      _different(result(), changed);
    }
    // Raw results hold plain maps. A mapper can return a list or a record.
    _same(GraphQLResult(data: _book()), GraphQLResult(data: _book()));
    _same(
      result().mapData((data) => [data.book!.label]),
      result().mapData((data) => [data.book!.label]),
    );
    _same(
      result().mapData((data) => (label: data.book!.label)),
      result().mapData((data) => (label: data.book!.label)),
    );
  });

  test('distinct drops refreshes that change nothing', () async {
    final error = {'message': 'Try later'};
    final server = _Server([
      {'data': _book()},
      {'data': _book()},
      {'data': _book(label: 'Emma')},
      {
        'data': _book(label: 'Emma'),
        'errors': [error],
      },
      {
        'data': _book(label: 'Emma'),
        'errors': [error],
      },
      {'data': _book()},
    ]);
    final client = GraphQLClient(server);
    addTearDown(client.close);
    final changes = StreamController<void>();
    final seen = client
        .watchQuery(GetBook(id: '42'), refreshOn: changes.stream)
        .distinct()
        .map((r) => (r.data!.book!.label, r.errors.length))
        .toList();
    for (var i = 1; i < server.answers.length; i++) {
      await Future<void>.delayed(Duration.zero);
      changes.add(null);
    }
    await changes.close();
    expect(await seen, [('Dune', 0), ('Emma', 0), ('Emma', 1), ('Dune', 0)]);
    expect(server.reads, server.answers.length);
  });
}
