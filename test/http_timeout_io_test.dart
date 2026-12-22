@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/io_client.dart';
import 'package:test/test.dart';

void main() {
  test('aborts only the stalled mutation body and never replays it', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final query = Completer<HttpResponse>();
    final disconnected = Completer<void>();
    final posts = <String>[];
    server.listen((request) async {
      expect(request.method, 'POST');
      final body = jsonDecode(
        await utf8.decoder.bind(request).join(),
      ) as Map<String, Object?>;
      final name = body['operationName'] as String;
      posts.add(name);
      expect(request.headers.value('x-operation'), name);
      if (name == 'Read') {
        query.complete(request.response);
        return;
      }

      // Leave the body incomplete and observe the peer closing the socket.
      // A timeout that only stops waiting on the Future would leave it open.
      final socket = await request.response.detachSocket(writeHeaders: false);
      addTearDown(socket.destroy);
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: 32\r\n\r\n{"data":');
      await socket.flush();
      await socket.drain<void>();
      disconnected.complete();
    });

    final http = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
    addTearDown(http.close);
    final client = GraphQLClient.http(
      Uri.http('127.0.0.1:${server.port}', '/graphql'),
      client: http,
      requestHeaders: (request) => {'X-Operation': request.operationName!},
      requestTimeout: const Duration(seconds: 10),
    );
    addTearDown(client.close);

    final pending = client.executeRaw(
      'query Read { count }',
      operationName: 'Read',
    );
    final response = await query.future.timeout(const Duration(seconds: 5));
    await expectLater(
      client.executeRaw(
        'mutation Increment { increment }',
        operationName: 'Increment',
        timeout: const Duration(milliseconds: 500),
      ),
      throwsA(
        isA<GraphQLTransportException>()
            .having((error) => error.cause, 'cause', isA<TimeoutException>())
            .having((e) => e.timeoutPhase, 'phase', GraphQLTimeoutPhase.http),
      ),
    );
    await disconnected.future.timeout(const Duration(seconds: 5));
    response.write('{"data":{"count":1}}');
    await response.close();
    expect((await pending).data, {'count': 1});
    expect(posts, ['Read', 'Increment']);
  });
}
