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

Use `wss://` when sending credentials. On both web and native platforms, `connectionParams` runs before each connection attempt. The client sends its return value in `connection_init` after the server negotiates the subprotocol. Adapt the key and token format to your server. Headers supplied to `GraphQLClient.http` apply only to HTTP operations.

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
// When the screen or service no longer needs events, stop this operation.
await listener.cancel();
```

## Share one WebSocket

By default, each listener opens a separate socket. Set `shareConnection: true`
to multiplex concurrent operations on one socket. Reuse the same transport
instance for listeners that share credentials, even across clients. Give
each account its own transport. Two transports with the same URL open
separate sockets.

```dart
final transport = WebSocketSubscriptionTransport(
  socketEndpoint,
  shareConnection: true,
  connectionParams: () async => {'Authorization': 'Bearer ${await readToken()}'},
  reconnectDelays: const [Duration(seconds: 1), Duration(seconds: 5)],
);
final left = GraphQLClient.http(httpEndpoint, subscriptionTransport: transport);
final right = GraphQLClient.http(httpEndpoint, subscriptionTransport: transport);

try {
  final first = left.subscribe(const WatchBook(id: '42')).first;
  final second = right.subscribe(const WatchBook(id: '43')).first;
  final (a, b) = await (first, second).wait;
  print(a.dataOrThrow.bookChanged?.title);
  print(b.dataOrThrow.bookChanged?.title);
} finally {
  left.close();
  right.close();
  await transport.close();
}
```

The first listener starts the handshake. Overlapping listeners wait for
the same `connection_ack` or join an already acknowledged socket. Each gets
a distinct operation ID, even for identical documents and variables.
Canceling sends `complete` only for an operation already sent. Late frames
for inactive IDs are ignored. Closing a client cancels only its own listeners.
After the last operation ends, the next listener starts a fresh connection.

An `error` or `complete` frame ends only the addressed operation. A failure
to encode variables or decode a GraphQL result also affects just that
listener. A malformed WebSocket message or a terminal connection error
ends all listeners on the socket.

The socket has one retry schedule. If configured, `resetRetriesAfter` counts
from the first `subscribe` on each socket. Each attempt fetches credentials once.
Joining during backoff uses the remaining budget. After a reconnect, the
transport sends all active operations and calls `onResubscribe` only for
repeat sends. Pausing one listener buffers its events while others continue.
If every listener is paused when a retry becomes due, it waits until one
resumes or a new listener joins.

### End a shared session

The code that creates the transport owns it. Close an individual client when
its screen goes away. Keep the transport open while other screens or services
still need it. At sign-out, cancel listeners to discard buffered events,
close the account's clients, then call `await transport.close()`. Clear the
account's cached data and create a fresh transport and clients for the next
account. Keep token providers scoped to their original account.

`transport.close()` permanently stops all remaining operations and retries
on that instance, including when `shareConnection` is false. Active streams
finish normally. Cleanup starts immediately and can be awaited repeatedly.
It does not wait for a pending credential lookup, a peer handshake or a paused
listener. A paused stream can still deliver buffered events when resumed.
Listening after closure yields a `GraphQLTransportException`, even if the
stream was created earlier.

The [offline example](../example/multiplex.dart) starts two clients against
a loopback server that disconnects once. Both resubscribe on the same socket.
The preview client closes after update 42. A late frame for the preview is
ignored, and the history still receives updates 42 and 43.

```sh
dart run example/multiplex.dart
dart test test/multiplex_test.dart test/multiplex_web_socket_test.dart
```

## Native upgrade headers and reconnects

Some gateways check credentials during the HTTP upgrade, before any GraphQL messages can flow. On native platforms use `upgradeHeaders` for that step. This example also opts in to three reconnect attempts. You can use either option independently.

```dart
final transport = WebSocketSubscriptionTransport(
  socketEndpoint,
  upgradeHeaders: () async => {
    'Authorization': 'Bearer ${await readToken()}',
  },
  connectionParams: () => {'locale': 'en'},
  reconnectDelays: const [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
  ],
);
```

Pass `transport` as the client's `subscriptionTransport`. Each attempt calls `upgradeHeaders` first, then `connectionParams`. Both callbacks can be asynchronous. Browser WebSockets cannot set custom upgrade headers. Supplying `upgradeHeaders` there raises a `GraphQLTransportException` on the stream before either callback runs. Use `connectionParams` on the web if your server accepts it.

The default retry schedule is empty. Each connection gets its own copy of the schedule. The example waits one second after the first transient failure, two after the second and four after the third. By default a successful connection leaves the remaining budget unchanged. Retries resubmit the same operation and variables. Intermediate failures stay off the stream. With the default `repeatLastReconnectDelay: false`, the next failure after the budget runs out ends the stream with a single error.

- A missing close code or code 1001, 1005, 1006, 1011, 1012, 1013 or 1014 allows a retry. Other close codes, including 1000 and 4403, end the stream.
- An upgrade timeout allows a retry. Native socket failures and HTTP 502, 503 or 504 during upgrade also qualify. Browsers can hide the reason for a rejected upgrade, so opaque handshake failures are terminal.
- Credential failures, acknowledgement timeouts, protocol errors, GraphQL `error` frames and server `complete` messages never trigger a retry.

### Switch accounts while credentials are pending

Give each account its own client, transport and token provider. On sign-out, await
`listener.cancel()` and close that account's client in a `finally` block.
Clear its cached data before starting the next account's subscription.

Canceling the last listener does not wait for a pending `upgradeHeaders` lookup. Fetch
Quest ignores both late headers and late errors. It skips `connectionParams`
and never opens a socket or schedules a retry for the cancelled listener.
The lookup itself can still run, so keep any token cache it updates scoped
to the original session.

The [offline example](../example/session_switch.dart) uses a native loopback
server and synthetic tokens. It waits until the new account subscribes to
the same catalog before releasing the old token. Only the new account
receives the update. Use `https://` and `wss://` for real credentials.

```sh
dart run example/session_switch.dart
dart test test/subscription_web_socket_test.dart --plain-name 'switch accounts'
```

## Long-running subscriptions

For a native app that listens for infrequent updates, you can check whether the peer still responds and replenish the retry budget after a stable connection. Both options default to `null` and work independently.

```dart
final transport = WebSocketSubscriptionTransport(
  socketEndpoint,
  pingInterval: const Duration(seconds: 30),
  reconnectDelays: const [Duration(seconds: 1), Duration(seconds: 5)],
  resetRetriesAfter: const Duration(minutes: 5),
);
```

On native platforms, `pingInterval` enables WebSocket control frames after the handshake. In this example the socket sends a ping after 30 seconds and allows another 30 seconds for a pong. A missed pong closes the socket with code 1001 and the normal retry rules apply. This checks the WebSocket peer only. A server can answer pings even if its GraphQL event source has stalled. A quiet subscription can stay open indefinitely. GraphQL JSON `ping` messages still receive `pong` replies independently.

On both web and native platforms, `resetRetriesAfter` counts uninterrupted time on one socket from the moment the client sends `subscribe`. Paused delivery and periods without events count. Fetching credentials, connecting, waiting for `connection_ack` and waiting between attempts do not count. In this example, after five minutes subscribed, the next transient loss starts again with the one-second delay. Repeated short connections still exhaust the two retries. Choose a threshold longer than the time it takes to detect a silent peer. If every connection reaches the threshold, retries can continue indefinitely.

Supply at least one millisecond for `pingInterval` and a positive duration for `resetRetriesAfter`. Omit `pingInterval` in browsers, where the application cannot send control pings. Invalid durations and unsupported browser options produce a `GraphQLTransportException` on the stream before any credential callback runs.

### Keep retrying through short disconnects

If the connection often drops before the reset threshold, set `repeatLastReconnectDelay` to `true` to keep the listener alive through successive transient failures.

```dart
final transport = WebSocketSubscriptionTransport(
  socketEndpoint,
  connectionParams: () async => {
    'Authorization': 'Bearer ${await readToken()}',
  },
  reconnectDelays: const [
    Duration(seconds: 1),
    Duration(seconds: 5),
    Duration(seconds: 30),
  ],
  repeatLastReconnectDelay: true,
  resetRetriesAfter: const Duration(minutes: 5),
);
```

This waits one second, then five, then 30 seconds for every subsequent retry. After five minutes continuously subscribed, the next transient failure again waits one second. Omit `resetRetriesAfter` to keep using the final delay once reached. Repeating requires a non-empty schedule with a final delay of at least one millisecond. An invalid schedule raises a `GraphQLTransportException` on the stream before either credential callback runs.

Terminal errors and completion still end the stream. During a prolonged outage, transient failures can keep triggering credential refreshes and connection attempts indefinitely. Choose a final delay that limits load on your service and cancel the listener when you no longer need it.

### Combine a subscription with a snapshot

Use `subscribeWithSnapshot` when the service exposes a read for the same resource as the live stream. The [offline ride example](../example/recovery.dart) combines generated operations with a [merge function](../example/readings.dart) that compares each sensor's elapsed time independently.

```dart
Stream<Readings> watchRide(GraphQLClient client, String id) {
  const Readings empty = (speed: null, cadence: null);
  return client.subscribeWithSnapshot(
    WatchReadings(rideId: id),
    snapshot: GetReadings(rideId: id),
    initial: empty,
    mergeEvent: (current, event) =>
        mergeReadings(current, event.readings.speed, event.readings.cadence),
    mergeSnapshot: (current, data) =>
        mergeReadings(current, data.readings.speed, data.readings.cadence),
    timeout: const Duration(seconds: 10),
  );
}
```

Listening starts the subscription and schedules an initial read. Every repeat send schedules another read, even on a quiet feed. Multiple signals during one read queue at most one follow-up. The timeout applies to each read separately. Enable reconnects on the transport for automatic recovery.

The stream uses `initial` as its starting state and emits only changes according to `==`. Records and [generated results](../README.md#compare-results-and-operations) compare by their contents. A result of the subscription never equals one of the query, so copy the fields you need into your own state. Return a new immutable state for a change. Both merge functions receive the latest state at delivery time. A delayed response may contain a newer cadence and an older speed. Keep the latest value of each.

The client uses `dataOrThrow` before merging. A partial event reports a
`GraphQLResponseException` and leaves the last state in place. Use
`listen(onData, onError: handleError)` with `cancelOnError` left false to receive later updates.
After a reconnect, a separately decoded snapshot equal to the last state
produces no duplicate. A changed snapshot or a valid live event can still
advance the state. Failed reads and merge failures also reach the error
handler. When the live stream ends or you cancel, the client stops the query
watch and signals cancellation to the transport.

The query can run before the server accepts the subscription. For guaranteed delivery of every intermediate event, use a service that supports cursor-based replay.

### Reconcile after reconnecting

A book can change during a disconnect and then stay quiet. Pass `onResubscribe` to `subscribe` or `subscribeRaw` to schedule a fresh query for just that listener. Two views can watch the same book using the same client. If only one reconnects, only that view needs to refresh.

```dart
Stream<GraphQLResult<WatchBookData>> watchOneBook(
  GraphQLClient client,
  String id,
  void Function(String id) scheduleRefresh,
) {
  return client.subscribe(
    WatchBook(id: id),
    onResubscribe: () => scheduleRefresh(id),
  );
}
```

Configure `reconnectDelays` on the WebSocket transport to enable retries. Adding the callback alone leaves retries disabled. The [offline example](../example/reconcile.dart) uses a simulated transport to trigger a refresh. It assumes the query and subscription return the same complete book with an increasing server revision.

```sh
dart run example/reconcile.dart
dart test test/reconcile_test.dart
```

For a shared observer, set `onResubscribe` on the transport instead. It receives the original request, so keep nested variable values immutable.

```dart
WebSocketSubscriptionTransport bookUpdates(
  Uri endpoint,
  void Function(String id) requestRefresh,
) {
  return WebSocketSubscriptionTransport(
    endpoint,
    reconnectDelays: const [Duration(seconds: 1), Duration(seconds: 5)],
    onResubscribe: (request) {
      if (request.operationName != 'WatchBook') return;
      if (request.variables['id'] case final String id) {
        requestRefresh(id);
      }
    },
  );
}
```

Each listener tracks its own sends. The first `subscribe` frame never triggers either callback, even after several failed connection attempts. On subsequent connections, the callbacks run once when the client queues `subscribe` after `connection_ack`. At this point the server has acknowledged the connection. It may still reject the operation.

When both callbacks are set, the transport observer runs first. The listener callback follows if the subscription is still active. Use one of them to schedule the query to avoid duplicate requests. Both run synchronously, including when a handshake already in progress finishes during a pause. They add no stream event. Handle refresh failures in your application. An uncaught callback exception reaches the listener's Dart error zone and leaves the socket running.

If you implement `GraphQLSubscriptionTransport`, call `request.notifyResubscribed()` once after queuing a repeat send. Skip the initial send, failed attempts and ordinary events. The client stops forwarding notifications when the stream ends or the listener cancels. No callback or notification data appears in the wire payload.

Updates can arrive while a refresh is in flight. If the server supplies revisions, apply snapshots and events only when their revision is newer than the stored one. For example, ignore a snapshot at revision 7 if an event has already advanced the book to revision 8. Discard late refreshes after cancellation or sign-out. Fetch Quest does not replay missed events. To drop an event that repeats the one before it, add `.distinct()` to the stream. For a service with cursor-based replay, start a new subscription with the last processed cursor.

### When each field has a timestamp

The [offline ride](../example/recovery.dart) selects the same
[sample fragment](../example/readings.graphql) in both operations. If your
server exposes one latest-reading field with a sensor argument, use a
different alias for each sensor. Select both the value and the timestamp
under each alias. Verify that both operations use the same clock, precision
and starting point for each sensor.

The [merge function](../example/readings.dart) compares each sample only
with the last accepted sample for that sensor. Here the connection drops
before any event arrives. Resubscribing starts a read while the feed is quiet.

| Source | Speed | Cadence | Emitted (km/h, rpm) |
| --- | --- | --- | --- |
| Initial query | 20 at 1 s | 75 at 1 s | 20, 75 |
| Live event | 24 at 5 s | null | 24, 75 |
| Delayed recovery query | 21 at 3 s | 80 at 4 s | 24, 80 |
| Conflicting event | 30 at 5 s | 90 at 4 s | No change |
| Live event | null | 82 at 6 s | 24, 82 |

Only a strictly newer sample replaces the current one. Zero is valid.
An explicit null leaves both the value and time unchanged. The server must
include both selected fields even when it has no new sample.
The first sample wins a tie. If corrections can share a timestamp, request
a server revision to break ties. If null means deletion, keep a timestamp
for the deletion so an older value cannot reappear.

The [manual refresh example](../example/readings.dart) also shows how to
handle overlapping reads with `onResubscribe`. A second query supersedes an
earlier failure, but either query can still supply a newer reading.

### Sign out while a snapshot is pending

Keep the listener returned by `watchRide(client, id).listen(...)`. On
sign-out, await cancellation before changing credentials. The
[ride example](../example/recovery.dart) uses a dedicated client with one
listener per session.

```dart
Future<void> signOut(
  GraphQLClient client,
  StreamSubscription<Readings> listener,
) async {
  try {
    await listener.cancel();
  } finally {
    client.close();
  }
}
```

Cancellation discards buffered events, stops retries and signals the
pending read to abort. A transport may still finish that read. Its result
won't reach the canceled listener. If your own handler awaits other work,
check that the session is still current before writing to a cache or view.

Clear the old account's state and [cache entries](scalars.md#comparing-values).
Start a fresh watch with the next account's credentials for both HTTP and
WebSocket, even when the ride ID is unchanged. The
[loopback test](../test/recovery_web_socket_test.dart) verifies that the old
socket receives `complete` and that neither a buffered event nor a late
snapshot appears in the new session.

```sh
dart run example/recovery.dart
dart run example/readings.dart
dart test test/readings_test.dart test/recovery_test.dart test/recovery_web_socket_test.dart
```

## Lifecycle and errors

- Each call returns a single-subscription stream. Listening opens a socket or joins a shared connection. The handshake timeout defaults to 30 seconds. After sending `connection_init`, the transport waits up to 10 seconds for `connection_ack` before failing. Set `connectTimeout` and `ackTimeout` independently. Neither limits the time spent fetching credentials.
- Each `next` message yields a result. Partial data can accompany GraphQL errors. An `error` message yields one final result containing the errors and ends the stream. A server `complete` ends it without a final result.
- A malformed message or decoding failure ends the stream with `GraphQLProtocolException`. A terminal connection failure emits `GraphQLTransportException`. Check `closeCode` for a WebSocket close code and `statusCode` for an HTTP upgrade response, when available. Avoid logging the underlying `cause`, which may contain sensitive details.
- Pausing a listener buffers events while the socket continues answering pings. If a retry delay expires while all listeners are paused, the next attempt waits for a resumed or new listener. Cancel for long pauses to avoid unbounded buffering.
- Cancellation sends `complete` for an active operation. Canceling the last listener stops any retry timer and closes the socket. Already running credential callbacks may finish, but their results are ignored once the socket is released. Leaving an `await for` loop with `break` cancels the listener.
- `client.close()` stops all subscriptions started by that client. Injected transports and HTTP clients remain caller-owned. Listening after close or without a configured subscription transport yields a `StateError`.

### Servers that send a single error object

By default, an `error` frame must carry a non-empty list of GraphQL errors. If your server sends a bare object such as `{"message":"Forbidden"}` in the frame's `payload`, enable `WebSocketSubscriptionTransport(socketEndpoint, allowSingleError: true)`. The client validates the object as a one-element list, delivers one final result and closes the stream. Malformed errors still produce a `GraphQLProtocolException`. The option applies only to WebSocket `error` frames. The `errors` field in `next` messages and HTTP responses still requires a non-empty list.

## Custom transports

If your link can return a stream of decoded GraphQL responses, pass its
subscribe method to `GraphQLSubscriptionTransport.fromCallback`. The
[offline adapter](../example/adapter.dart) has this shape.

```dart
final transport = GraphQLSubscriptionTransport.fromCallback(link.subscribe);
final client = GraphQLClient.http(endpoint, subscriptionTransport: transport);
```

The method receives a JSON payload and a required named callback
`onQueued`. Call it once **after each successful queue operation**, including
the first. The adapter tracks sends separately for each listener. It calls
`request.notifyResubscribed()` from the second send onward. Failed attempts,
socket handshakes and incoming events do not count as sends.

If the link exposes only responses, you can still adapt its stream.
Leave `onQueued` unused and expect no resubscription callback. In both
cases, make sure canceling the stream stops the operation and its retries.

```sh
dart run example/adapter.dart
dart test test/adapter_test.dart
```

### Implement the transport directly

Implement `GraphQLSubscriptionTransport.subscribe(GraphQLRequest request)` to use an existing connection pool or another streaming protocol. Return a `Stream<Map<String, Object?>>` of decoded GraphQL response objects, such as `{'data': {'bookChanged': null}}`. Deliver GraphQL errors in the response's `errors` field. Reserve stream errors for terminal failures and release the operation when the listener cancels. Both `GraphQLClient.http` and `GraphQLClient` accept the resulting `subscriptionTransport`.

If an existing client represents an absent errors list as `errors: null`, remove that key in the bridge before returning the stream. Fetch Quest expects a non-empty list whenever `errors` is present. This adapter preserves the original response and leaves malformed values visible to validation.

```dart
Stream<Map<String, Object?>> bridge(Stream<Map<String, Object?>> events) =>
    events.map((event) {
      if (!event.containsKey('errors') || event['errors'] != null) return event;
      return Map<String, Object?>.of(event)..remove('errors');
    });
```
