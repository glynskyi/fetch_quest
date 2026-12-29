import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'catalog.g.dart';

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final endpoint = Uri.http('127.0.0.1:${server.port}', '/graphql');
  server.listen(_serve);

  final client = GraphQLClient.http(
    endpoint,
    subscriptionTransport: WebSocketSubscriptionTransport(
      endpoint.replace(scheme: 'ws'),
      shareConnection: true,
    ),
  );
  try {
    // Listen concurrently. The preview cancels after one event, while the
    // history keeps receiving updates over the same connection.
    final preview = client.subscribe(const WatchCatalog()).first;
    final history = client.subscribe(const WatchCatalog()).toList();
    final (first, events) = await (preview, history).wait;
    print('Preview received #${first.dataOrThrow.updated.id}');
    final ids = events.map((event) => '#${event.dataOrThrow.updated.id}');
    print('History received ${ids.join(', ')}');
  } finally {
    client.close();
    await server.close(force: true);
  }
}

// A loopback server for this demo. Each connection has its own operation IDs.
Future<void> _serve(HttpRequest request) async {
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
          for (final id in active) {
            update(id, '42', 'Ada');
          }
        }
      case 'complete':
        active.remove(message['id']);
        final remaining = active.single;
        update(remaining, '43', 'Mary');
        socket.add(jsonEncode({'type': 'complete', 'id': remaining}));
    }
  }
}
