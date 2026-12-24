import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';

import 'readings.dart' show Json, OfflineRide, Readings, mergeReadings;
import 'readings.g.dart';

/// Both operations read the same ride and use the same elapsed time per field.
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

Json _readings(int speed, int cadence, int elapsed) => {
  'data': {
    'readings': {
      'speed': {'elapsedMs': elapsed, 'value': speed},
      'cadence': {'elapsedMs': elapsed, 'value': cadence},
    },
  },
};

Future<void> main() async {
  final recovery = Completer<Json>();
  var reads = 0;
  final server = OfflineRide((_) async {
    if (++reads == 1) return _readings(20, 75, 1000);
    return recovery.future;
  });
  final client = GraphQLClient(server, subscriptionTransport: server);
  final done = Completer<void>();
  final listener = watchRide(client, 'ride-1').listen((state) {
    print('${state.speed?.value} km/h, ${state.cadence?.value} rpm');
    if (state.speed?.value == 20) {
      // The subscription reconnects after missing the 80 rpm sample.
      server.watch.notifyResubscribed();
      server.events.add({
        'data': {
          'readings': {
            'speed': {'elapsedMs': 5000, 'value': 24},
          },
        },
      });
    } else if (state.cadence?.value == 75) {
      // This snapshot has older speed but newer cadence.
      recovery.complete(_readings(21, 80, 4000));
    } else {
      done.complete();
    }
  }, onError: done.completeError);
  try {
    await done.future;
  } finally {
    await listener.cancel();
    client.close();
    await server.events.close();
  }
}
