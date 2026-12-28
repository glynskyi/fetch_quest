import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';

import 'catalog.g.dart';

/// Bind both credential callbacks to one account's token provider.
GraphQLClient catalogSession(
  Uri endpoint,
  Uri socketEndpoint,
  Future<String> Function() readToken,
) {
  Future<Map<String, String>> headers() async => {
    'Authorization': 'Bearer ${await readToken()}',
  };

  return GraphQLClient.http(
    endpoint,
    requestHeaders: (_) => headers(),
    subscriptionTransport: WebSocketSubscriptionTransport(
      socketEndpoint,
      upgradeHeaders: headers,
    ),
  );
}

Future<void> main() async {
  final started = Completer<void>();
  final oldToken = Completer<String>();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final endpoint = Uri.http('127.0.0.1:${server.port}', '/graphql');
  final socketEndpoint = endpoint.replace(scheme: 'ws');
  server.listen((request) => _serve(request, oldToken));
  try {
    final previous = catalogSession(endpoint, socketEndpoint, () {
      started.complete();
      return oldToken.future;
    });
    final listener = previous
        .subscribe(const WatchCatalog())
        .listen((_) => throw StateError('Unexpected update after sign-out'));
    await started.future;

    // Sign out without waiting for the old account's token.
    try {
      await listener.cancel();
    } finally {
      previous.close();
    }

    final current = catalogSession(endpoint, socketEndpoint, () async => 'new');
    try {
      final event = await current.subscribe(const WatchCatalog()).first;
      final item = event.dataOrThrow.updated;
      print('New account received ${item.gqlTypeName} #${item.id}');
    } finally {
      current.close();
    }
  } finally {
    await server.close(force: true);
  }
}

// Only the loopback demo uses plaintext WebSockets and synthetic tokens.
Future<void> _serve(HttpRequest request, Completer<String> oldToken) async {
  if (request.headers.value('authorization') != 'Bearer new') {
    throw StateError('Unexpected account at upgrade');
  }
  final socket = await WebSocketTransformer.upgrade(
    request,
    protocolSelector: (_) => 'graphql-transport-ws',
  );
  await for (final frame in socket) {
    final message = jsonDecode(frame as String) as Map<String, Object?>;
    switch (message['type']) {
      case 'connection_init':
        socket.add(jsonEncode({'type': 'connection_ack'}));
      case 'subscribe':
        // The slow lookup finishes only once the new account is subscribed.
        oldToken.complete('old');
        socket.add(
          jsonEncode({
            'type': 'next',
            'id': message['id'],
            'payload': {
              'data': {
                'updated': {'__typename': 'Author', 'id': '42', 'name': 'Ada'},
              },
            },
          }),
        );
    }
  }
}
