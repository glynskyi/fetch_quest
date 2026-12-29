import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

const _protocol = 'graphql-transport-ws';

final class LoopbackServer {
  LoopbackServer(this.endpoint, this._peers);

  final Uri endpoint;
  final StreamIterator<SocketPeer> _peers;
  int attempts = 0;
  bool get connected => attempts > 0;

  Future<SocketPeer> get peer async {
    expect(await _peers.moveNext(), isTrue);
    return _peers.current;
  }

  static Future<LoopbackServer> bind({bool negotiate = true}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final peers = StreamController<SocketPeer>();
    final server = LoopbackServer(
      Uri.parse('ws://127.0.0.1:${http.port}/graphql'),
      StreamIterator(peers.stream),
    );
    addTearDown(server._peers.cancel);
    http.listen((request) async {
      server.attempts++;
      final authorization = request.headers.value('authorization');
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
      peers.add(SocketPeer(socket, authorization));
    });
    return server;
  }

  GraphQLClient client({
    bool shareConnection = false,
    FutureOr<Map<String, Object?>> Function()? connectionParams,
    FutureOr<Map<String, String>> Function()? upgradeHeaders,
    bool allowSingleError = false,
    List<Duration> reconnectDelays = const [],
    void Function(GraphQLRequest)? onResubscribe,
    bool repeatLastReconnectDelay = false,
    Duration? resetRetriesAfter,
    Duration? pingInterval,
    Duration ackTimeout = const Duration(seconds: 10),
  }) {
    final client = GraphQLClient.http(
      Uri.parse('https://example.test'),
      subscriptionTransport: WebSocketSubscriptionTransport(
        endpoint,
        shareConnection: shareConnection,
        connectionParams: connectionParams,
        upgradeHeaders: upgradeHeaders,
        allowSingleError: allowSingleError,
        reconnectDelays: reconnectDelays,
        onResubscribe: onResubscribe,
        repeatLastReconnectDelay: repeatLastReconnectDelay,
        resetRetriesAfter: resetRetriesAfter,
        pingInterval: pingInterval,
        ackTimeout: ackTimeout,
      ),
    );
    addTearDown(client.close);
    return client;
  }
}

final class SocketPeer {
  SocketPeer(this.socket, this.authorization)
    : messages = StreamIterator<Object?>(socket);

  final String? authorization;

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
