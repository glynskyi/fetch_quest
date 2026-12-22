import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/partial_data.dart' show readingList;

void main() {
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
