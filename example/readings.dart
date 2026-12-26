import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';

import 'readings.g.dart';

typedef Readings = ({FragmentSample? speed, FragmentSample? cadence});

// For each field, the server uses the same ride clock and precision in
// both operations. A null or omitted field leaves the sample and its time
// unchanged. Keep the first sample on a tie, even if its value is zero.
FragmentSample? _newer(FragmentSample? current, FragmentSample? incoming) {
  if (current == null) return incoming;
  if (incoming == null) return current;
  return incoming.elapsedMs > current.elapsedMs ? incoming : current;
}

/// Merge a live event or a snapshot into the current ride.
Readings mergeReadings(
  Readings current,
  FragmentSample? speed,
  FragmentSample? cadence,
) => (
  speed: _newer(current.speed, speed),
  cadence: _newer(current.cadence, cadence),
);

/// Cancel this listener before switching rides or signing out.
final class RideFeed {
  RideFeed(
    this.client,
    this.rideId, {
    required this.onReadings,
    required this.onError,
  }) {
    _listener = client
        .subscribe(
          WatchReadings(rideId: rideId),
          onResubscribe: () {
            _latestRefresh = _refresh(++_generation);
          },
        )
        .listen(
          _onEvent,
          onError: (Object error) {
            // A stream error is terminal, even before onDone runs.
            _active = false;
            onError(error);
          },
          onDone: () => _active = false,
        );
  }

  final GraphQLClient client;
  final String rideId;
  final void Function(Readings) onReadings;
  final void Function(Object) onError;
  late final StreamSubscription<GraphQLResult<WatchReadingsData>> _listener;
  Readings _current = (speed: null, cadence: null);
  bool _active = true;
  int _generation = 0;
  Future<void>? _latestRefresh;

  /// The latest snapshot attempt, or null until the first resubscription.
  Future<void>? get latestRefresh => _latestRefresh;

  void _onEvent(GraphQLResult<WatchReadingsData> result) {
    // Reject partial results but keep listening for the next event.
    if (result.errors.isNotEmpty || result.data == null) {
      onError(GraphQLResponseException(result));
      return;
    }
    final event = result.data!.readings;
    _merge(event.speed, event.cadence);
  }

  Future<void> _refresh(int generation) async {
    final GetReadingsDataReadings snapshot;
    try {
      final result = await client.execute(GetReadings(rideId: rideId));
      snapshot = result.dataOrThrow.readings;
    } on Exception catch (error) {
      // Only a newer refresh supersedes a failure. A live event may
      // update just one field, leaving the other in need of a snapshot.
      if (_active && generation == _generation) onError(error);
      return;
    }
    // Even an earlier request can return the newest sample for one field.
    if (_active) _merge(snapshot.speed, snapshot.cadence);
  }

  void _merge(FragmentSample? speed, FragmentSample? cadence) {
    final next = mergeReadings(_current, speed, cadence);
    if (next == _current) return;
    _current = next;
    onReadings(next);
  }

  Future<void> cancel() {
    _active = false;
    return _listener.cancel();
  }
}

typedef Json = Map<String, Object?>;

/// An offline ride with a snapshot that can arrive after a live event.
final class OfflineRide
    implements GraphQLTransport, GraphQLSubscriptionTransport {
  OfflineRide(this.query);

  final Future<Json> Function(GraphQLRequest) query;
  final events = StreamController<Json>();
  late final GraphQLRequest watch;

  @override
  Future<Json> send(GraphQLRequest request) => query(request);

  @override
  Stream<Json> subscribe(GraphQLRequest request) {
    watch = request;
    return events.stream;
  }
}

Future<void> main() async {
  final snapshot = Completer<Json>();
  final server = OfflineRide((_) => snapshot.future);
  final client = GraphQLClient(server, subscriptionTransport: server);
  final firstEvent = Completer<void>();
  final feed = RideFeed(
    client,
    'ride-1',
    onReadings: (readings) {
      print('${readings.speed?.value} km/h, ${readings.cadence?.value} rpm');
      if (!firstEvent.isCompleted) firstEvent.complete();
    },
    onError: (error) => print('Readings unavailable (${error.runtimeType})'),
  );
  try {
    server.watch.notifyResubscribed();
    server.events.add({
      'data': {
        'readings': {
          'speed': {'elapsedMs': 5000, 'value': 24},
          'cadence': {'elapsedMs': 2000, 'value': 75},
        },
      },
    });
    await firstEvent.future;

    // Keep live speed at 24 km/h but recover the missed 80 rpm sample.
    snapshot.complete({
      'data': {
        'readings': {
          'speed': {'elapsedMs': 3000, 'value': 20},
          'cadence': {'elapsedMs': 4000, 'value': 80},
        },
      },
    });
    await feed.latestRefresh;
  } finally {
    await feed.cancel();
    client.close();
    await server.events.close();
  }
}
