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

/// Await this before replacing the account's credentials or starting a new ride.
/// This client belongs to one session with a single ride listener.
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

Json _sample(int time, int value) => {'elapsedMs': time, 'value': value};

Json _readings(Json fields) => {
  'data': {'readings': fields},
};

Future<void> main() async {
  final recovery = Completer<Json>();
  var reads = 0;
  final server = OfflineRide((_) async {
    if (++reads == 1) {
      return _readings({
        'speed': _sample(1000, 20),
        'cadence': _sample(1000, 75),
      });
    }
    return recovery.future;
  });
  final client = GraphQLClient(server, subscriptionTransport: server);
  final done = Completer<void>();
  void handleError(Object error, StackTrace stack) {
    if (error is GraphQLResponseException && error.result.isPartial) {
      print('Incomplete readings. Keeping the last samples.');
      return;
    }
    done.completeError(error, stack);
  }

  final listener = watchRide(client, 'ride-1').listen((state) {
    print('${state.speed?.value} km/h, ${state.cadence?.value} rpm');
    if (state.speed?.value == 20) {
      // Discard this partial event, including its newer speed.
      server.events.add({
        ..._readings({'speed': _sample(5500, 27), 'cadence': null}),
        'errors': [
          {'message': 'Missing cadence'},
        ],
      });
      // The subscription reconnects after missing the 80 rpm sample.
      server.watch.notifyResubscribed();
      server.events.add(
        _readings({'speed': _sample(5000, 24), 'cadence': null}),
      );
    } else if (state.cadence?.value == 75) {
      // This snapshot has older speed but newer cadence.
      recovery.complete(
        _readings({'speed': _sample(3000, 21), 'cadence': _sample(4000, 80)}),
      );
    } else if (state.cadence?.value == 80) {
      // Neither conflicting value wins a tie. Only the next cadence
      // advances, and a null speed leaves the previous speed intact.
      server.events
        ..add(
          _readings({'speed': _sample(5000, 30), 'cadence': _sample(4000, 90)}),
        )
        ..add(_readings({'speed': null, 'cadence': _sample(6000, 82)}));
    } else {
      done.complete();
    }
  }, onError: handleError);
  try {
    await done.future;
  } finally {
    await signOut(client, listener);
    await server.events.close();
  }
}
