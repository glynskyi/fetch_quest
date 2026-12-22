@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

const _document = r'subscription Watch($id: ID!) { value(id: $id) }';
const _protocol = 'graphql-transport-ws';

void main() {
  test(
    'negotiates the protocol, answers pings and streams until complete',
    () async {
      final server = await _Server.bind();
      final client = server.client(
        connectionParams: () async => {'token': 'fresh'},
      );
      final results = client
          .subscribeRaw(
            _document,
            operationName: 'Watch',
            variables: {'id': '42'},
          )
          .toList();

      final peer = await server.peer;
      expect(await peer.read(), {
        'type': 'connection_init',
        'payload': {'token': 'fresh'},
      });
      peer.send({
        'type': 'ping',
        'payload': {'seq': 2},
      });
      expect(await peer.read(), {
        'type': 'pong',
        'payload': {'seq': 2},
      });
      peer.send({'type': 'pong'});
      peer.send({
        'type': 'connection_ack',
        'payload': {'server': 'ok'},
      });
      final request = await peer.read();
      final id = request['id'];
      expect(id, isA<String>());
      expect(request, {
        'type': 'subscribe',
        'id': id,
        'payload': {
          'query': _document,
          'operationName': 'Watch',
          'variables': {'id': '42'},
        },
      });

      for (final value in [1, 2]) {
        peer.send({
          'type': 'next',
          'id': id,
          'payload': {
            'data': {'value': value},
            'errors': [
              {'message': 'Partial'},
            ],
          },
        });
      }
      peer.send({'type': 'complete', 'id': id});
      final events = await results;
      expect(events.map((e) => e.data?['value']), [1, 2]);
      expect(events.last.errors.single.message, 'Partial');
      await peer.expectClosed(1000);
    },
  );

  test(
    'error frame delivers a final GraphQL result without waiting for complete',
    () async {
      final server = await _Server.bind();
      final result = server.client().subscribeRaw(_document).single;
      final peer = await server.peer;
      final id = await peer.acknowledge();
      peer.send({
        'type': 'error',
        'id': id,
        'payload': [
          {
            'message': 'Forbidden',
            'extensions': {'code': 'DENIED'},
          },
        ],
      });
      final event = await result;
      expect(event.data, isNull);
      expect(event.errors.single.extensions, {'code': 'DENIED'});
      await peer.expectClosed(1000);
    },
  );

  test('cancellation sends complete even for an idle paused stream', () async {
    final server = await _Server.bind();
    final listener = server.client().subscribeRaw(_document).listen(null);
    final peer = await server.peer;
    final id = await peer.acknowledge();
    listener.pause();
    peer.send({'type': 'ping'});
    expect(await peer.read(), {'type': 'pong'});
    await listener.cancel();
    expect(await peer.read(), {'type': 'complete', 'id': id});
    await peer.expectClosed(1000);
  });

  test(
    'client close before acknowledgement closes without sending complete',
    () async {
      final server = await _Server.bind();
      final client = server.client();
      final events = client.subscribeRaw(_document).toList();
      final peer = await server.peer;
      expect(await peer.read(), {'type': 'connection_init'});
      client.close();
      expect(await events, isEmpty);
      await peer.expectClosed(1000);
    },
  );

  test('acknowledgement deadline expires on a silent connection', () async {
    final server = await _Server.bind();
    final client = server.client(ackTimeout: const Duration(milliseconds: 100));
    final check = expectLater(
      client.subscribeRaw(_document),
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
    final peer = await server.peer;
    expect(await peer.read(), {'type': 'connection_init'});
    await check;
    await peer.expectClosed(4504);
  });

  test(
    'unexpected socket closure preserves code and hides server reason',
    () async {
      final server = await _Server.bind();
      final check = expectLater(
        server.client().subscribeRaw(_document),
        emitsError(
          isA<GraphQLTransportException>()
              .having((error) => error.closeCode, 'code', 4403)
              .having(
                (error) => error.toString(),
                'message',
                isNot(contains('secret')),
              ),
        ),
      );
      final peer = await server.peer;
      await peer.read();
      await peer.socket.close(4403, 'secret');
      await check;
    },
  );

  test('rejects invalid messages and out-of-order results', () async {
    for (final frame in [
      'not JSON',
      '{"type":"next","id":"1","payload":{"data":null}}',
      '{"type":"connection_ack","payload":false}',
      '{"type":"ka"}',
    ]) {
      final server = await _Server.bind();
      final check = expectLater(
        server.client().subscribeRaw(_document),
        emitsInOrder([emitsError(isA<GraphQLProtocolException>()), emitsDone]),
      );
      final peer = await server.peer;
      await peer.read();
      peer.socket.add(frame);
      await check;
      await peer.expectClosed(4400);
    }
  });

  test(
    'rejects duplicate acknowledgement and malformed operation messages',
    () async {
      for (final frame in <Map<String, Object?>>[
        {'type': 'connection_ack'},
        {'type': 'next', 'payload': false},
        {'type': 'error', 'payload': []},
        {'type': 'complete', 'id': 'unexpected'},
      ]) {
        final server = await _Server.bind();
        final check = expectLater(
          server.client().subscribeRaw(_document),
          emitsError(isA<GraphQLProtocolException>()),
        );
        final peer = await server.peer;
        final id = await peer.acknowledge();
        peer.send({'id': id, ...frame});
        await check;
        await peer.expectClosed(4400);
      }
    },
  );

  test('requires subprotocol agreement before sending credentials', () async {
    final server = await _Server.bind(negotiate: false);
    final client = server.client(connectionParams: () => {'token': 'private'});
    await expectLater(
      client.subscribeRaw(_document),
      emitsError(isA<GraphQLProtocolException>()),
    );
    await (await server.peer).expectClosed(4400);
  });

  test(
    'auth failures and invalid JSON parameters surface on the stream',
    () async {
      final server = await _Server.bind();
      final invalid = server.client(
        connectionParams: () => {'token': Object()},
      );
      final failed = server.client(
        connectionParams: () async => throw StateError('secret'),
      );
      await expectLater(
        invalid.subscribeRaw(_document),
        emitsError(isA<GraphQLProtocolException>()),
      );
      await expectLater(
        failed.subscribeRaw(_document),
        emitsError(isA<GraphQLTransportException>()),
      );
    },
  );

  test(
    'cancel does not wait for credentials or start a late subscription',
    () async {
      final credentials = Completer<Map<String, Object?>>();
      final server = await _Server.bind();
      final client = server.client(connectionParams: () => credentials.future);
      final listener = client.subscribeRaw(_document).listen(null);
      await listener.cancel();
      credentials.complete({'token': 'late'});
      await Future<void>.delayed(Duration.zero);
      expect(server.connected, isFalse);
    },
  );

  for (final cancel in [true, false]) {
    final action = cancel ? 'cancellation' : 'timeout';
    test('handshake $action disconnects a silent TCP peer', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final incoming = server.first;
      final transport = WebSocketSubscriptionTransport(
        Uri.parse('ws://127.0.0.1:${server.port}'),
        connectTimeout: cancel
            ? const Duration(seconds: 10)
            : const Duration(milliseconds: 300),
      );
      final stream = transport.subscribe(GraphQLRequest(_document));
      final listener = cancel ? stream.listen(null) : null;
      final check = cancel
          ? null
          : expectLater(
              stream,
              emitsInOrder([
                emitsError(isA<GraphQLTransportException>()),
                emitsDone,
              ]),
            );
      final peer = await incoming;
      addTearDown(peer.destroy);
      final messages = StreamIterator(peer);
      expect(await messages.moveNext(), isTrue);
      await listener?.cancel();
      await check;
      while (await messages.moveNext()) {
        // Drain any remaining fragments of the upgrade request until EOF.
      }
    });
  }

  test('invalid variables produce a protocol error before subscribe', () async {
    final server = await _Server.bind();
    final check = expectLater(
      server.client().subscribeRaw(_document, variables: {'id': Object()}),
      emitsError(isA<GraphQLProtocolException>()),
    );
    final peer = await server.peer;
    await peer.read();
    peer.send({'type': 'connection_ack'});
    await check;
    await peer.expectClosed(4400);
  });

  test('a failed WebSocket handshake reports one transport failure', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.close();
    });
    final transport = WebSocketSubscriptionTransport(
      Uri.parse('ws://127.0.0.1:${http.port}'),
    );
    await expectLater(
      transport.subscribe(GraphQLRequest(_document)),
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
  });
}

final class _Server {
  _Server(this.endpoint, this.peer, this._request);

  final Uri endpoint;
  final Future<_Peer> peer;

  final Completer<void> _request;
  bool get connected => _request.isCompleted;

  static Future<_Server> bind({bool negotiate = true}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final peer = Completer<_Peer>();
    final received = Completer<void>();
    http.listen((request) async {
      received.complete();
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: negotiate
            ? (offered) {
                expect(offered, contains(_protocol));
                return _protocol;
              }
            : null,
      );
      addTearDown(socket.close);
      peer.complete(_Peer(socket));
    });
    return _Server(
      Uri.parse('ws://127.0.0.1:${http.port}/graphql'),
      peer.future,
      received,
    );
  }

  GraphQLClient client({
    FutureOr<Map<String, Object?>> Function()? connectionParams,
    Duration ackTimeout = const Duration(seconds: 10),
  }) {
    final client = GraphQLClient.http(
      Uri.parse('https://example.test'),
      subscriptionTransport: WebSocketSubscriptionTransport(
        endpoint,
        connectionParams: connectionParams,
        ackTimeout: ackTimeout,
      ),
    );
    addTearDown(client.close);
    return client;
  }
}

final class _Peer {
  _Peer(this.socket) : messages = StreamIterator<Object?>(socket);

  final WebSocket socket;
  final StreamIterator<Object?> messages;

  void send(Map<String, Object?> message) => socket.add(jsonEncode(message));

  Future<Map<String, Object?>> read() async {
    expect(await messages.moveNext(), isTrue);
    return jsonDecode(messages.current as String) as Map<String, Object?>;
  }

  Future<String> acknowledge() async {
    expect(await read(), {'type': 'connection_init'});
    send({'type': 'connection_ack'});
    final request = await read();
    expect(request['type'], 'subscribe');
    return request['id'] as String;
  }

  Future<void> expectClosed(int code) async {
    expect(await messages.moveNext(), isFalse);
    expect(socket.closeCode, code);
  }
}
