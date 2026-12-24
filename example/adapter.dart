import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';

import 'catalog.g.dart';

typedef Json = Map<String, Object?>;

/// An offline link. Each operation has its own connection.
final class OfflineLink {
  final active = <OfflineOperation>[];

  Stream<Json> subscribe(Json payload, {required void Function() onQueued}) {
    final operation = OfflineOperation(payload, onQueued);
    final events = operation.events;
    events.onListen = () => active.add(operation);
    events.onCancel = () => active.remove(operation);
    return events.stream.map((event) {
      // This link represents an absent errors list as null.
      if (!event.containsKey('errors') || event['errors'] != null) return event;
      return Json.of(event)..remove('errors');
    });
  }
}

final class OfflineOperation(
  final Json payload,
  final void Function() _onQueued,
) {
  final events = StreamController<Json>();
  final outgoing = <Json>[];

  // Simulate the connection becoming ready, initially or after a disconnect.
  void connected({bool writable = true}) {
    if (!events.hasListener || !writable) return;
    outgoing.add(payload);
    // Signal every successful send. The adapter calls
    // request.notifyResubscribed() only for repeat sends by this listener.
    _onQueued();
  }
}

Future<void> main() async {
  final link = OfflineLink();
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    subscriptionTransport: GraphQLSubscriptionTransport.fromCallback(
      link.subscribe,
    ),
  );
  const watch = WatchCatalog();
  final shelf = client
      .subscribe(watch, onResubscribe: () => print('Refresh shelf'))
      .listen((result) => print('Shelf update ${result.data?.updated.id}'));
  final search = client
      .subscribe(watch, onResubscribe: () => print('Refresh search'))
      .listen((result) => print('Search update ${result.data?.updated.id}'));
  try {
    final [shelfConnection, searchConnection] = link.active;
    shelfConnection.connected();
    searchConnection.connected();

    // Only the shelf reconnects. A repeat send triggers a refresh even
    // when the server has no updates to send.
    shelfConnection.connected(writable: false);
    shelfConnection.connected();
  } finally {
    await shelf.cancel();
    await search.cancel();
    client.close();
  }
}
