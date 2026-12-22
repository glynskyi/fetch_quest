# GraphQL subscriptions

Generate a subscription with the same CLI that generates queries and mutations. For example, add this type to the [quickstart schema](../README.md#1-save-your-schema-and-operation) and save the operation below in `books.graphql`.

```graphql
type Subscription {
  bookChanged(id: ID!): Book
}
```

```graphql
subscription WatchBook($id: ID!) {
  bookChanged(id: $id) { title }
}
```

```sh
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart books.graphql
```

The generated `WatchBook` implements `Subscription<T>`. Pass it to `subscribe` for a stream of typed results. The Dart type checker rejects `execute(const WatchBook(id: '42'))`.

## Connect and listen

Use the WebSocket endpoint advertised by your server. It must negotiate [`graphql-transport-ws`](https://github.com/enisdenjo/graphql-ws/blob/master/PROTOCOL.md). The older `graphql-ws` subprotocol is unsupported.

```dart
import 'package:fetch_quest/fetch_quest.dart';

import 'books.g.dart';

Future<void> watchBook(
  Uri httpEndpoint,
  Uri socketEndpoint,
  Future<String> Function() readToken,
) async {
  final client = GraphQLClient.http(
    httpEndpoint,
    subscriptionTransport: WebSocketSubscriptionTransport(
      socketEndpoint,
      connectionParams: () async => {
        'Authorization': 'Bearer ${await readToken()}',
      },
    ),
  );

  try {
    await for (final result in client.subscribe(const WatchBook(id: '42'))) {
      for (final error in result.errors) {
        print(error.message);
      }
      if (result.data?.bookChanged case final book?) {
        print(book.title);
      }
    }
  } on GraphQLTransportException catch (error) {
    print(error.closeCode ?? error.message);
  } on GraphQLProtocolException catch (error) {
    print(error.message);
  } finally {
    client.close();
  }
}
```

Use `wss://` when sending credentials. The optional `connectionParams` callback runs once per subscription before opening the socket. Its return value becomes the `connection_init` payload. Adapt the key and token format to your server. HTTP headers apply only to HTTP requests.

For a raw document, use the same configured client. Each result contains a nullable data map, errors and optional extensions.

```dart
final events = client.subscribeRaw(
  r'subscription WatchBook($id: ID!) { bookChanged(id: $id) { title } }',
  operationName: 'WatchBook',
  variables: {'id': '42'},
);

final listener = events.listen(
  (result) => print(result.data?['bookChanged']),
  onError: (Object error) => print(error),
);
// When the screen or service no longer needs events, release its connection.
await listener.cancel();
```

## Lifecycle and errors

- Each call returns a single-subscription stream. Listening opens one socket. The handshake timeout defaults to 30 seconds. After sending `connection_init`, the transport waits up to 10 seconds for `connection_ack` before failing. Set `connectTimeout` and `ackTimeout` independently. Neither limits the time spent fetching credentials.
- Each `next` message yields a result. Partial data can accompany GraphQL errors. An `error` message yields one final result containing the errors and ends the stream. A server `complete` ends it without a final result.
- A malformed message or decoding failure ends the stream with `GraphQLProtocolException`. A timeout, failed handshake or unexpected disconnect ends it with `GraphQLTransportException`. Check `closeCode` for a server-provided WebSocket close code. Avoid logging the underlying `cause`, which may contain sensitive details.
- Pausing a listener buffers events while the socket continues answering pings. Cancel for long pauses to avoid unbounded buffering. Cancellation sends `complete` for an active operation and closes its socket. Leaving an `await for` loop with `break` cancels the listener.
- `client.close()` stops all subscriptions started by that client. Injected transports and HTTP clients remain caller-owned. Listening after close or without a configured subscription transport yields a `StateError`.
- There is no automatic reconnect or replay. To resume, call `subscribe` again. Use an application-level cursor or refresh the current data if missing events matters.

## Custom transports

Implement `GraphQLSubscriptionTransport.subscribe(GraphQLRequest request)` to use an existing connection pool or another streaming protocol. Return a `Stream<Map<String, Object?>>` of decoded GraphQL response objects, such as `{'data': {'bookChanged': null}}`. Deliver GraphQL errors in the response's `errors` field. Reserve stream errors for terminal failures and release the operation when the listener cancels. Both `GraphQLClient.http` and `GraphQLClient` accept the resulting `subscriptionTransport`.
