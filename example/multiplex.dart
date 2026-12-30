import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'catalog.g.dart';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final endpoint = Uri.http('127.0.0.1:${server.port}', '/graphql');
  var connections = 0;
  server.listen((request) => _serve(request, disconnect: ++connections == 1));

  // Both clients belong to the same account. A fresh transport per account
  // keeps credentials and retries separate even when the endpoint is shared.
  final transport = WebSocketSubscriptionTransport(
    endpoint.replace(scheme: 'ws'),
    shareConnection: true,
    connectionParams: () => {'account': 'demo'},
    reconnectDelays: const [Duration(milliseconds: 100)],
  );
  final preview = GraphQLClient.http(
    endpoint,
    subscriptionTransport: transport,
  );
  final history = GraphQLClient.http(
    endpoint,
    subscriptionTransport: transport,
  );
  try {
    final first = preview.subscribe(const WatchCatalog()).forEach((event) {
      print('Preview received #${event.dataOrThrow.updated.id}');
      preview.close(); // The history keeps its operation on the same socket.
    });
    final all = history
        .subscribe(
          const WatchCatalog(),
          onResubscribe: () => print('History resubscribed'),
        )
        .toList();
    final (_, events) = await (first, all).wait;
    final ids = events.map((event) => '#${event.dataOrThrow.updated.id}');
    print('History received ${ids.join(', ')}');
  } finally {
    preview.close();
    history.close();
    await transport.close(); // Permanently retire this account's transport.
    await server.close(force: true);
  }
}

// A loopback server for this demo. Each connection has its own operation IDs.
Future<void> _serve(HttpRequest request, {required bool disconnect}) async {
  final socket = await WebSocketTransformer.upgrade(
    request,
    protocolSelector: (_) => 'graphql-transport-ws',
  );
  final active = <String>{};

  void update(String operationId, String authorId, String name) {
    socket.add(
      jsonEncode({
        'type': 'next',
        'id': operationId,
        'payload': {
          'data': {
            'updated': {'__typename': 'Author', 'id': authorId, 'name': name},
          },
        },
      }),
    );
  }

  await for (final frame in socket) {
    final message = jsonDecode(frame as String) as Map<String, Object?>;
    switch (message['type']) {
      case 'connection_init':
        socket.add(jsonEncode({'type': 'connection_ack'}));
      case 'subscribe':
        active.add(message['id'] as String);
        if (active.length == 2) {
          if (disconnect) {
            // Simulate a restart after both clients subscribe.
            await socket.close(1001);
            return;
          }
          for (final id in active) {
            update(id, '42', 'Ada');
          }
        }
      case 'complete':
        final stopped = message['id'] as String;
        active.remove(stopped);
        update(stopped, '99', 'Late'); // Ignored by the transport.
        final remaining = active.single;
        update(remaining, '43', 'Mary');
        socket.add(jsonEncode({'type': 'complete', 'id': remaining}));
    }
  }
}
