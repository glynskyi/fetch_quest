@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/io_client.dart';
import 'package:test/test.dart';

void main() {
  test('sends plain JSON in UTF-8 and never retries a 415', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final types = <String?>[];
    final bodies = <String>[];
    server.listen((request) async {
      final type = request.headers.value(HttpHeaders.contentTypeHeader);
      types.add(type);
      bodies.add(await utf8.decoder.bind(request).join());
      if (type == 'application/json') {
        request.response.write('{"data":{"save":true}}');
      } else {
        request.response.statusCode = HttpStatus.unsupportedMediaType;
      }
      await request.response.close();
    });

    const withCharset = 'application/json; charset=utf-8';
    final http = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
    addTearDown(http.close);
    final client = GraphQLClient.http(
      Uri.http('127.0.0.1:${server.port}', '/graphql'),
      client: http,
      requestHeaders: (request) => {
        if (request.operationName == 'Override') 'Content-Type': withCharset,
      },
      requestTimeout: const Duration(seconds: 5),
    );
    addTearDown(client.close);

    const variables = {'name': 'Łucja 📚'};
    final result = await client.executeRaw(
      r'mutation Save($name: String!) { save(name: $name) }',
      operationName: 'Save',
      variables: variables,
    );
    expect(result.data, {'save': true});
    await expectLater(
      client.executeRaw(
        r'mutation Override($name: String!) { save(name: $name) }',
        operationName: 'Override',
        variables: variables,
      ),
      throwsA(
        isA<GraphQLTransportException>().having(
          (e) => e.statusCode,
          'status',
          415,
        ),
      ),
    );
    expect(types, ['application/json', withCharset]);
    for (final body in bodies) {
      expect(
        (jsonDecode(body) as Map<String, Object?>)['variables'],
        variables,
      );
    }
  });
}
