@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// Native HTTP clients can implement both interfaces for connection failures.
final class _SocketFailure extends http.ClientException
    implements SocketException {
  _SocketFailure() : super('private network details');

  @override
  InternetAddress? get address => null;

  @override
  OSError? get osError => null;

  @override
  int? get port => null;
}

void main() {
  test(
    'native causes identify failures without exposing network details',
    () async {
      for (final (cause, expected) in [
        (const SocketException('private'), GraphQLTransportFailureKind.socket),
        (_SocketFailure(), GraphQLTransportFailureKind.socket),
        (const HandshakeException('private'), GraphQLTransportFailureKind.tls),
        (TimeoutException('private'), GraphQLTransportFailureKind.timeout),
      ]) {
        final httpClient = MockClient((_) async => throw cause);
        final client = GraphQLClient.http(
          Uri.https('example.test', '/graphql'),
          client: httpClient,
        );
        addTearDown(httpClient.close);
        addTearDown(client.close);
        await expectLater(
          client.executeRaw('query Ping { ok }'),
          throwsA(
            isA<GraphQLTransportException>()
                .having((e) => e.failureKind, 'kind', expected)
                .having((e) => e.timeoutPhase, 'request deadline', isNull)
                .having(
                  (e) => e.requestStage,
                  'stage',
                  GraphQLRequestStage.inFlight,
                )
                .having((e) => e.cause, 'cause', same(cause))
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(contains('private')),
                ),
          ),
        );
      }
    },
  );

  test('classifies the cause of a wrapped WebSocket failure', () {
    final error = GraphQLTransportException(
      'Upgrade failed.',
      cause: WebSocketChannelException.from(const SocketException('private')),
    );
    expect(error.failureKind, GraphQLTransportFailureKind.socket);
    expect(error.toString(), isNot(contains('private')));
  });
}
