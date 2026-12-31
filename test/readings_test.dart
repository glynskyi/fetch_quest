import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/readings.dart' show Json, OfflineRide, Readings, RideFeed;

Json sample(int elapsedMs, int value) => {
  'elapsedMs': elapsedMs,
  'value': value,
};

Json readings({Json? speed, Json? cadence}) => {
  'data': {
    'readings': {'speed': speed, 'cadence': cadence},
  },
};

void main() {
  late OfflineRide server;
  late RideFeed feed;
  late Completer<Json> snapshot;
  late Completer<void> firstEvent;
  late List<Readings> updates;
  late List<Object> errors;
  late void Function(Object) report;

  setUp(() {
    firstEvent = Completer<void>();
    updates = [];
    errors = [];
    report = errors.add;
    server = OfflineRide((request) {
      expect(request.operationName, 'GetReadings');
      expect(request.variables, server.watch.variables);
      snapshot = Completer<Json>();
      return snapshot.future;
    });
    final client = GraphQLClient(server, subscriptionTransport: server);
    feed = RideFeed(
      client,
      'ride-1',
      onReadings: (value) {
        updates.add(value);
        if (!firstEvent.isCompleted) firstEvent.complete();
      },
      onError: (error) => report(error),
    );
    addTearDown(server.events.close);
    addTearDown(client.close);
    addTearDown(feed.cancel);
  });

  Future<void> refresh(Json result) async {
    server.watch.notifyResubscribed();
    snapshot.complete(result);
    await feed.latestRefresh;
  }

  test('a quiet reconnect queries the same ride', () async {
    expect(server.watch.operationName, 'WatchReadings');
    expect(server.watch.variables, {'rideId': 'ride-1'});
    expect(feed.latestRefresh, isNull);
    await refresh(readings(speed: sample(1000, 0)));
    expect(updates.single.speed?.value, 0);
    expect(updates.single.cadence, isNull);
    expect(errors, isEmpty);
  });

  test('a delayed snapshot fills the gap without rolling back speed', () async {
    server.watch.notifyResubscribed();
    server.events.add(
      readings(speed: sample(5000, 24), cadence: sample(2000, 75)),
    );
    await firstEvent.future;
    snapshot.complete(
      readings(speed: sample(3000, 20), cadence: sample(4000, 80)),
    );
    await feed.latestRefresh;
    expect(updates.map((r) => r.speed?.value), [24, 24]);
    expect(updates.map((r) => r.cadence?.value), [75, 80]);
    expect(updates.last.speed?.elapsedMs, 5000);
    expect(updates.last.cadence?.elapsedMs, 4000);
    expect(errors, isEmpty);
  });

  test(
    'live events also compare each field and ignore nulls and ties',
    () async {
      await refresh(
        readings(speed: sample(2000, 24), cadence: sample(5000, 80)),
      );
      server.events
        ..add(readings())
        ..add(readings(cadence: sample(5000, 90)))
        ..add(readings(speed: sample(3000, 25), cadence: sample(4000, 70)))
        ..add(readings(speed: sample(3000, 30)));
      await server.events.close();
      expect(updates.map((r) => r.speed?.value), [24, 25]);
      expect(updates.map((r) => r.cadence?.value), [80, 80]);
      expect(errors, isEmpty);
    },
  );

  test(
    'missing fields report an error while nulls preserve both clocks',
    () async {
      await refresh(
        readings(speed: sample(5000, 0), cadence: sample(4000, 80)),
      );
      await refresh({
        'data': {
          'readings': {'cadence': null},
        },
      });
      expect(errors.single, isA<GraphQLProtocolException>());
      errors.clear();
      await refresh(readings());
      await refresh(
        readings(speed: sample(5000, 30), cadence: sample(4000, 90)),
      );
      expect(updates.single.speed?.value, 0);
      expect(updates.single.cadence?.value, 80);
      await refresh(
        readings(speed: sample(6000, 24), cadence: sample(3000, 75)),
      );
      expect(updates.last.speed?.value, 24);
      expect(updates.last.cadence?.elapsedMs, 4000);
      expect(errors, isEmpty);
    },
  );

  test('an earlier request can return the newest speed', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    await refresh(readings(speed: sample(2000, 20), cadence: sample(4000, 80)));
    earlier.complete(
      readings(speed: sample(5000, 25), cadence: sample(3000, 75)),
    );
    await processed;
    expect(updates.map((r) => r.speed?.value), [20, 25]);
    expect(updates.map((r) => r.cadence?.value), [80, 80]);
    expect(errors, isEmpty);
  });

  test('only the latest refresh reports failure after a live sample', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    server.events.add(readings(speed: sample(1000, 20)));
    await firstEvent.future;
    earlier.completeError(const GraphQLTransportException('Offline'));
    await processed;
    const failure = GraphQLTransportException('Unavailable');
    snapshot.completeError(failure);
    await feed.latestRefresh;
    expect(errors, [same(failure)]);
    expect(updates.single.speed?.value, 20);
  });

  test('partial results are rejected without stopping the feed', () async {
    final partial = {
      ...readings(speed: sample(2000, 20)),
      'errors': [
        {'message': 'Missing cadence'},
      ],
    };
    await refresh(partial);
    server.events
      ..add(partial)
      ..add(readings(speed: sample(1000, 15)));
    await firstEvent.future;
    expect(updates.single.speed?.value, 15);
    expect(errors, [
      isA<GraphQLResponseException>(),
      isA<GraphQLResponseException>(),
    ]);
  });

  test('cancellation discards pending successes and failures', () async {
    server.watch.notifyResubscribed();
    final earlier = snapshot;
    final processed = feed.latestRefresh;
    server.watch.notifyResubscribed();
    await feed.cancel();
    expect(server.events.hasListener, isFalse);
    earlier.complete(readings(speed: sample(1000, 20)));
    snapshot.completeError(const GraphQLTransportException('Offline'));
    await processed;
    await feed.latestRefresh;
    expect(updates, isEmpty);
    expect(errors, isEmpty);
  });

  test('normal completion discards a pending snapshot', () async {
    server.watch.notifyResubscribed();
    await server.events.close();
    // Let the client forward onDone from the transport to the feed.
    await Future<void>.delayed(Duration.zero);
    snapshot.complete(readings(speed: sample(1000, 20)));
    await feed.latestRefresh;
    expect(updates, isEmpty);
    expect(errors, isEmpty);
  });

  test('a stream error invalidates pending work before onDone', () async {
    server.watch.notifyResubscribed();
    report = (error) {
      errors.add(error);
      snapshot.complete(readings(speed: sample(1000, 20)));
    };
    const failure = GraphQLTransportException('Connection lost');
    server.events.addError(failure);
    await feed.latestRefresh;
    expect(errors, [same(failure)]);
    expect(updates, isEmpty);
  });
}
