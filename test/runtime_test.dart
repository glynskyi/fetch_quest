import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  final endpoint = Uri.parse('https://example.test/graphql');

  test('sends a UTF-8 GraphQL POST and decodes typed data', () async {
    final httpClient = MockClient((request) async {
      expect(request.url, endpoint);
      expect(request.method, 'POST');
      expect(request.headers['authorization'], 'Bearer test');
      expect(
        request.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(
        request.headers['accept'],
        contains('application/graphql-response+json'),
      );
      expect(jsonDecode(utf8.decode(request.bodyBytes)), {
        'query': _Greeting().document,
        'operationName': 'Greeting',
        'variables': {'name': 'Łucja'},
      });
      return http.Response.bytes(
        utf8.encode('{"data":{"greeting":"Cześć, Łucja!"}}'),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final client = GraphQLClient.http(
      endpoint,
      client: httpClient,
      headers: {'Authorization': 'Bearer test'},
    );
    addTearDown(httpClient.close);
    addTearDown(client.close);

    final result = await client.execute(_Greeting());

    expect(result.data, 'Cześć, Łucja!');
    expect(result.errors, isEmpty);
    expect(result.extensions, isNull);
  });

  test('retains partial data, error details and extensions', () async {
    final transport = _Transport((request) async {
      expect(request.toJson(), {
        'query': '{ greeting }',
        'variables': {'if': null},
      });
      return {
        'data': {'greeting': 'Hi', 'friends': null},
        'errors': [
          {
            'message': 'Friend unavailable',
            'path': ['friends', 1, 'name'],
            'locations': [
              {'line': 2, 'column': 3},
            ],
            'extensions': {'code': 'UNAVAILABLE'},
          },
        ],
        'extensions': {'trace': 'sample'},
      };
    });
    final client = GraphQLClient(transport);
    addTearDown(client.close);

    final result = await client.executeRaw(
      '{ greeting }',
      variables: {'if': null},
    );

    expect(result.data, {'greeting': 'Hi', 'friends': null});
    expect(result.extensions, {'trace': 'sample'});
    final error = result.errors.single;
    expect(error.message, 'Friend unavailable');
    expect(error.path, ['friends', 1, 'name']);
    expect(error.locations!.single.line, 2);
    expect(error.locations!.single.column, 3);
    expect(error.extensions, {'code': 'UNAVAILABLE'});
  });

  test('returns GraphQL request errors on a GraphQL JSON HTTP 400', () async {
    final httpClient = MockClient(
      (_) async => http.Response(
        '{"errors":[{"message":"Invalid variables"}]}',
        400,
        headers: {
          'content-type': 'application/graphql-response+json; charset=utf-8',
        },
      ),
    );
    final client = GraphQLClient.http(endpoint, client: httpClient);
    addTearDown(httpClient.close);
    addTearDown(client.close);

    final result = await client.execute(_Greeting());

    expect(result.data, isNull);
    expect(result.errors.single.message, 'Invalid variables');
  });

  test(
    'reports an unsuccessful non-GraphQL HTTP response without its body',
    () async {
      final httpClient = MockClient(
        (_) async => http.Response('private body', 503),
      );
      final client = GraphQLClient.http(endpoint, client: httpClient);
      addTearDown(httpClient.close);
      addTearDown(client.close);

      await expectLater(
        client.executeRaw('{ greeting }'),
        throwsA(
          isA<GraphQLTransportException>()
              .having((error) => error.statusCode, 'status code', 503)
              .having(
                (error) => error.toString(),
                'message',
                isNot(contains('private body')),
              ),
        ),
      );
    },
  );

  test('wraps network and response decoding failures', () async {
    final network = GraphQLClient(
      _Transport((_) async => throw StateError('sensitive URL')),
    );
    addTearDown(network.close);
    await expectLater(
      network.executeRaw('{ greeting }'),
      throwsA(
        isA<GraphQLTransportException>().having(
          (error) => error.toString(),
          'message',
          isNot(contains('sensitive URL')),
        ),
      ),
    );

    final invalid = GraphQLClient(
      _Transport(
        (_) async => {
          'data': {'greeting': 123},
        },
      ),
    );
    addTearDown(invalid.close);
    await expectLater(
      invalid.execute(_Greeting()),
      throwsA(isA<GraphQLProtocolException>()),
    );
  });

  test('rejects malformed UTF-8 and invalid response shapes', () async {
    final httpClient = MockClient(
      (_) async => http.Response.bytes([0xff], 200),
    );
    final client = GraphQLClient.http(endpoint, client: httpClient);
    addTearDown(httpClient.close);
    addTearDown(client.close);
    await expectLater(
      client.executeRaw('{ greeting }'),
      throwsA(isA<GraphQLProtocolException>()),
    );

    for (final body in <Map<String, Object?>>[
      {},
      {'data': []},
      {'errors': []},
      {
        'errors': [
          {'message': 123},
        ],
      },
    ]) {
      final client = GraphQLClient(_Transport((_) async => body));
      addTearDown(client.close);
      await expectLater(
        client.executeRaw('{ greeting }'),
        throwsA(isA<GraphQLProtocolException>()),
      );
    }
  });

  test('rejects variables that cannot be encoded as JSON', () async {
    final httpClient = MockClient(
      (_) async => throw StateError('Unexpected POST'),
    );
    final client = GraphQLClient.http(endpoint, client: httpClient);
    addTearDown(httpClient.close);
    addTearDown(client.close);

    await expectLater(
      client.executeRaw('{ greeting }', variables: {'name': Object()}),
      throwsA(isA<GraphQLProtocolException>()),
    );
  });

  test(
    'closing the GraphQL client leaves an injected HTTP client open',
    () async {
      final httpClient = _TrackedClient();
      addTearDown(httpClient.close);
      final client = GraphQLClient.http(endpoint, client: httpClient);
      client.close();
      client.close();

      expect(httpClient.closed, isFalse);
      await expectLater(client.executeRaw('{ greeting }'), throwsStateError);
    },
  );

  test('distinguishes omitted inputs from present null values', () {
    const omitted = Optional<String?>.absent();
    const explicitNull = Optional<String?>.value(null);
    const explicitValue = Optional<String?>.value('hello');

    expect(omitted, isA<Absent<String?>>());
    expect(explicitNull, isA<Present<String?>>());
    expect(explicitValue, isA<Present<String?>>());
    expect(
      {
        'omitted': omitted,
        'null': explicitNull,
        'value': explicitValue,
      }.entries.fold(<String, Object?>{}, (input, entry) {
        if (entry.value case Present(:final value)) input[entry.key] = value;
        return input;
      }),
      {'null': null, 'value': 'hello'},
    );
  });
}

final class _Greeting implements Operation<String> {
  @override
  String get document =>
      r'query Greeting($name: String) { greeting(name: $name) }';

  @override
  String get operationName => 'Greeting';

  @override
  Map<String, Object?> get variables => {'name': 'Łucja'};

  @override
  String decode(Map<String, Object?> data) => data['greeting'] as String;
}

final class _Transport implements GraphQLTransport {
  _Transport(this._send);

  final Future<Map<String, Object?>> Function(GraphQLRequest) _send;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) => _send(request);
}

final class _TrackedClient extends MockClient {
  _TrackedClient() : super((_) async => http.Response('{}', 200));

  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}
