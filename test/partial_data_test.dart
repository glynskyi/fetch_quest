import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart' show GetBook;
import '../example/partial_data.dart' show readingList;

void main() {
  test(
    'a failed decoder preserves server errors and extensions privately',
    () async {
      final httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'data': {
              'book': {'label': 42},
            },
            'errors': [
              {
                'message': 'private error',
                'path': ['book', 'label'],
              },
            ],
            'extensions': {'trace': 'private id'},
          }),
          200,
        ),
      );
      final client = GraphQLClient.http(
        Uri.https('books.example', '/graphql'),
        client: httpClient,
      );
      addTearDown(httpClient.close);
      addTearDown(client.close);
      await expectLater(
        client.execute(const GetBook(id: '42')),
        throwsA(
          isA<GraphQLProtocolException>()
              .having((e) => e.rawResult?.data?['book'], 'raw book', {
                'label': 42,
              })
              .having((e) => e.rawResult?.errors.single.path, 'path', [
                'book',
                'label',
              ])
              .having(
                (e) => e.rawResult?.extensions?['trace'],
                'trace',
                'private id',
              )
              .having(
                (e) => e.toString(),
                'summary',
                isNot(contains('private')),
              ),
        ),
      );
    },
  );

  test('strict data access distinguishes a valid false value from null', () {
    expect(GraphQLResult(data: false).dataOrThrow, isFalse);
    final empty = GraphQLResult<String>(data: null);
    expect(() => empty.dataOrThrow, throwsA(isA<GraphQLResponseException>()));
    final mapped = GraphQLResult(data: true).mapData<String?>((_) => null);
    expect(() => mapped.dataOrThrow, throwsA(isA<GraphQLResponseException>()));
  });

  test(
    'strict access preserves the entire response without logging its contents',
    () {
      final errors = [
        GraphQLError(message: 'private message', path: ['profile']),
        GraphQLError(message: 'private detail'),
      ];
      for (final data in [null, 'private data']) {
        final result = GraphQLResult(
          data: data,
          errors: errors,
          extensions: {'trace': 'private id'},
        );
        expect(
          () => result.dataOrThrow,
          throwsA(
            isA<GraphQLResponseException>()
                .having((e) => e.result, 'response', same(result))
                .having((e) => e.errors, 'ordered errors', errors)
                .having(
                  (e) => e.toString(),
                  'safe summary',
                  isNot(contains('private')),
                ),
          ),
        );
      }
    },
  );

  test('mapData retains all errors and snapshots without copying them', () {
    final first = GraphQLError(
      message: 'Missing title',
      path: ['books', 2, 'title'],
      locations: [const GraphQLErrorLocation(line: 3, column: 5)],
      extensions: {'code': 'UNAVAILABLE'},
    );
    final second = GraphQLError(message: 'Backup in use');
    final errors = [first, second];
    final extensions = {'requestId': 'abc'};
    final source = GraphQLResult(
      data: [3, 4],
      errors: errors,
      extensions: extensions,
    );
    errors.clear();
    extensions.clear();
    var calls = 0;
    final GraphQLResult<int> mapped = source.mapData((values) {
      calls++;
      return values.length;
    });
    expect(calls, 1);
    expect(mapped.data, 2);
    expect(mapped.isPartial, isTrue);
    expect(mapped.errors, same(source.errors));
    expect(mapped.errors, [first, second]);
    expect(mapped.extensions, same(source.extensions));
    expect(mapped.extensions, {'requestId': 'abc'});
    expect(mapped.errors.clear, throwsUnsupportedError);
    expect(mapped.extensions!.clear, throwsUnsupportedError);
  });

  test('null data skips the mapper, including when T is nullable', () {
    final error = GraphQLError(message: 'Unavailable');
    final result = GraphQLResult<int?>(data: null, errors: [error]);
    final mapped = result.mapData<String>((_) => fail('No data to map'));
    expect(mapped.isPartial, isFalse);
    expect(mapped.data, isNull);
    expect(mapped.errors.single, same(error));
    expect(mapped.extensions, isNull);
  });

  test('partial status describes the current data after a projection', () {
    final result = GraphQLResult(data: 0, errors: [GraphQLError(message: 'x')]);
    expect(result.isPartial, isTrue);
    final mapped = result.mapData<String?>((_) => null);
    expect(mapped.data, isNull);
    expect(mapped.isPartial, isFalse);
    expect(mapped.errors, same(result.errors));
    expect(GraphQLResult(data: false).isPartial, isFalse);
  });

  test('application mapping errors propagate unchanged', () {
    final failure = StateError('Application rule');
    final result = GraphQLResult(data: 42);
    expect(() => result.mapData((_) => throw failure), throwsA(same(failure)));
  });

  test('the offline example keeps usable aliases and every failure', () async {
    final httpClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      expect(body['operationName'], 'ReadingList');
      return http.Response(
        jsonEncode({
          'data': {
            'featured': {'title': 'A Small Planet'},
            'next': null,
            'archive': null,
          },
          'errors': [
            {
              'message': 'Unavailable',
              'path': ['next'],
            },
            {
              'message': 'Forbidden',
              'path': ['archive'],
            },
          ],
          'extensions': {'requestId': 'abc'},
        }),
        200,
      );
    });
    addTearDown(httpClient.close);
    final client = GraphQLClient.http(
      Uri.https('books.example', '/graphql'),
      client: httpClient,
    );
    addTearDown(client.close);
    final result = await readingList(client);
    expect(result.data, {'featured': 'A Small Planet'});
    expect(result.isPartial, isTrue);
    expect(result.errors.map((e) => e.message), ['Unavailable', 'Forbidden']);
    expect(result.errors.last.path, ['archive']);
    expect(result.extensions?['requestId'], 'abc');
  });
}
