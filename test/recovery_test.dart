import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/readings.dart' show Json, Readings;
import '../example/readings.g.dart';
import '../example/recovery.dart' show signOut, watchRide;

typedef _Feed = ({GraphQLRequest request, StreamController<Json> events});

final class _Server implements GraphQLTransport, GraphQLSubscriptionTransport {
  final feeds = <_Feed>[];
  final reads = <GraphQLRequest>[];
  final replies = <Completer<Json>>[];

  @override
  Stream<Json> subscribe(GraphQLRequest request) {
    final events = StreamController<Json>();
    feeds.add((request: request, events: events));
    return events.stream;
  }

  @override
  Future<Json> send(GraphQLRequest request) {
    reads.add(request);
    final reply = Completer<Json>();
    replies.add(reply);
    return reply.future;
  }
}

Json _data(int time, int speed, [int? cadence]) => {
  'data': {
    'readings': {
      'speed': {'elapsedMs': time, 'value': speed},
      'cadence': cadence == null ? null : {'elapsedMs': time, 'value': cadence},
    },
  },
};

// Let subscription delivery and the deferred query turn both finish.
Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  late _Server server;
  late GraphQLClient client;
  late List<Readings> values;
  late List<Object> errors;
  late StreamSubscription<Readings> listener;

  setUp(() {
    server = _Server();
    client = GraphQLClient(server, subscriptionTransport: server);
    values = [];
    errors = [];
    addTearDown(client.close);
  });

  Future<void> start() async {
    final ride = watchRide(client, 'bike');
    expect(server.feeds, isEmpty);
    expect(server.reads, isEmpty);
    listener = ride.listen(values.add, onError: errors.add);
    addTearDown(listener.cancel);
    await _flush();
    expect(server.feeds.single.request.operationName, 'WatchReadings');
    expect(server.reads.single.operationName, 'GetReadings');
    expect(server.reads.single.variables, {'rideId': 'bike'});
    expect(
      server.reads.single.variables,
      server.feeds.single.request.variables,
    );
  }

  test(
    'recovers a missed field without rolling back newer live data',
    () async {
      await start();
      final feed = server.feeds.single;
      server.replies.single.complete(_data(1, 21, 70));
      await _flush();
      expect(values.single.speed!.value, 21);
      feed.request.notifyResubscribed();
      await _flush();
      expect(server.reads, hasLength(2));
      feed.events.add(_data(5, 24));
      await _flush();
      server.replies.last.complete(_data(4, 20, 80));
      await _flush();
      feed.events
        ..add(_data(4, 19, 65))
        ..add(_data(3, 0, 0));
      await feed.events.close();
      await listener.asFuture<void>();
      expect(values.map((r) => (r.speed!.value, r.cadence!.value)), [
        (21, 70),
        (24, 70),
        (24, 80),
      ]);
      expect(server.reads, hasLength(2));
      expect(errors, isEmpty);
    },
  );

  test('partial events preserve state across equal snapshots', () async {
    final snapshots = <GetReadingsData>[];
    final pair = client.subscribeWithSnapshot(
      const WatchReadings(rideId: 'bike'),
      snapshot: const GetReadings(rideId: 'bike'),
      initial: null as FragmentSample?,
      mergeEvent: (_, event) => event.readings.speed,
      mergeSnapshot: (_, data) {
        snapshots.add(data);
        return data.readings.speed;
      },
    );
    final speeds = <int?>[];
    final states = pair.listen(
      (sample) => speeds.add(sample?.value),
      onError: errors.add,
    );
    addTearDown(states.cancel);
    await _flush();
    final feed = server.feeds.single;
    server.replies.single.complete(_data(1, 20));
    await _flush();
    feed.events.add({
      ..._data(2, 99),
      'errors': [
        {'message': 'Missing cadence'},
      ],
    });
    await _flush();
    final failure = errors.single as GraphQLResponseException;
    expect(failure.result.isPartial, isTrue);
    expect(failure.errors.single.message, 'Missing cadence');
    expect(speeds, [20]);

    feed.request.notifyResubscribed();
    await _flush();
    server.replies.last.complete(_data(1, 20));
    await _flush();
    expect(snapshots, hasLength(2));
    expect(snapshots.last, isNot(same(snapshots.first)));
    expect(
      snapshots.last.readings.speed,
      isNot(same(snapshots.first.readings.speed)),
    );
    expect(snapshots.last, snapshots.first);
    expect(speeds, [20]);

    feed.request.notifyResubscribed();
    await _flush();
    server.replies.last.complete(_data(3, 21));
    await _flush();
    feed.events.add(_data(4, 22));
    await _flush();
    expect(server.reads, hasLength(3));
    expect(speeds, [20, 21, 22]);
    expect(errors, hasLength(1));
  });

  test('quiet reconnects coalesce and belong to just one listener', () async {
    await start();
    final second = watchRide(client, 'bike').listen((_) => fail('other watch'));
    addTearDown(second.cancel);
    await _flush();
    expect(server.reads, hasLength(2));
    final request = server.feeds.first.request;
    for (var i = 0; i < 50; i++) {
      request.notifyResubscribed();
    }
    await _flush();
    expect(server.reads, hasLength(2));
    server.replies.first.complete(_data(1, 1));
    await _flush();
    expect(server.reads, hasLength(3));
    server.replies.last.complete(_data(2, 0));
    await _flush();
    await listener.cancel();
    request.notifyResubscribed();
    await _flush();
    expect(server.reads, hasLength(3));
    expect(values.map((r) => r.speed!.value), [1, 0]);
    expect(server.feeds.first.events.hasListener, isFalse);
    expect(server.feeds.last.events.hasListener, isTrue);
    expect(server.reads[1].isAborted, isFalse);
  });

  test('query and partial failures leave the last state usable', () async {
    await start();
    final feed = server.feeds.single;
    feed.events.add(_data(2, 10));
    await _flush();
    final partial = {
      ..._data(9, 99),
      'errors': [
        {'message': 'Partial data'},
      ],
    };
    server.replies.single.complete(partial);
    feed.events.add(partial);
    await _flush();
    expect(errors, everyElement(isA<GraphQLResponseException>()));
    expect(errors, hasLength(2));
    feed.request.notifyResubscribed();
    await _flush();
    server.replies.last.completeError(
      const GraphQLTransportException('Offline'),
    );
    await _flush();
    expect(errors.last, isA<GraphQLTransportException>());
    feed.request.notifyResubscribed();
    await _flush();
    server.replies.last.complete(_data(3, 20));
    await _flush();
    expect(values.map((r) => r.speed!.value), [10, 20]);
  });

  test('pause coalesces retries, resume continues both sources', () async {
    await start();
    final feed = server.feeds.single;
    server.replies.single.complete(_data(1, 10));
    await _flush();
    listener.pause();
    expect(feed.events.isPaused, isTrue);
    feed.events.add(_data(5, 30));
    for (var i = 0; i < 10; i++) {
      feed.request.notifyResubscribed();
    }
    await _flush();
    expect(server.reads, hasLength(1));
    expect(values, hasLength(1));
    listener.resume();
    await _flush();
    expect(server.reads, hasLength(2));
    server.replies.last.complete(_data(3, 20));
    await _flush();
    expect(values.map((r) => r.speed!.value), [10, 30]);
  });

  test('cancel waits for cleanup and aborts even when paused', () async {
    await start();
    final feed = server.feeds.single;
    final released = Completer<void>();
    feed.events.onCancel = () => released.future;
    listener.pause();
    feed.request.notifyResubscribed();
    var canceled = false;
    final done = listener.cancel().then((_) => canceled = true);
    await _flush();
    expect(server.reads.single.isAborted, isTrue);
    expect(feed.events.hasListener, isFalse);
    expect(canceled, isFalse);
    released.complete();
    await done;
    server.replies.single.complete(_data(1, 10));
    await _flush();
    expect(values, isEmpty);
    expect(errors, isEmpty);
  });

  test(
    'sign-out waits for cleanup and isolates a new account on the same ride',
    () async {
      await start();
      final old = server.feeds.single;
      server.replies.single.complete(_data(5, 25, 70));
      await _flush();
      expect(values.single.speed!.value, 25);
      old.request.notifyResubscribed();
      await _flush();
      expect(server.reads, hasLength(2));
      final recovery = server.replies.last;
      final released = Completer<void>();
      old.events.onCancel = () => released.future;
      var signedOut = false;
      final leaving = signOut(client, listener).then((_) => signedOut = true);
      await _flush();
      expect(server.reads.last.isAborted, isTrue);
      expect(old.events.hasListener, isFalse);
      expect(signedOut, isFalse);
      released.complete();
      await leaving;
      await expectLater(
        watchRide(client, 'bike'),
        emitsInOrder([emitsError(isStateError), emitsDone]),
      );

      values.clear();
      final next = GraphQLClient(server, subscriptionTransport: server);
      addTearDown(next.close);
      final other = watchRide(
        next,
        'bike',
      ).listen(values.add, onError: errors.add);
      addTearDown(other.cancel);
      await _flush();
      // A transport may ignore the abort signal and deliver a delayed response.
      recovery.complete(_data(99, 99, 99));
      old.events.add(_data(100, 100, 100));
      old.request.notifyResubscribed();
      await _flush();
      expect(values, isEmpty);
      expect(server.reads, hasLength(3));
      server.replies.last.complete(_data(1, 10));
      await _flush();
      expect(values.single.speed!.value, 10);
      expect(values.single.cadence, isNull);
      expect(errors, isEmpty);
    },
  );

  for (final end in ['done', 'error', 'client close']) {
    test('$end stops pending snapshots and reconnects', () async {
      await start();
      final feed = server.feeds.single;
      feed.request.notifyResubscribed();
      switch (end) {
        case 'error':
          feed.events.addError(const GraphQLTransportException('Lost'));
        case 'done':
          await feed.events.close();
        default:
          listener.pause();
          client.close();
          listener.resume();
      }
      await _flush();
      expect(server.reads.single.isAborted, isTrue);
      expect(feed.events.hasListener, isFalse);
      server.replies.single.completeError(StateError('late failure'));
      feed.request.notifyResubscribed();
      await _flush();
      expect(server.reads, hasLength(1));
      expect(values, isEmpty);
      expect(
        errors,
        end == 'error' ? [isA<GraphQLTransportException>()] : isEmpty,
      );
    });
  }

  test(
    'setup errors and immediate cancellation avoid starting a read',
    () async {
      final missing = GraphQLClient(server);
      addTearDown(missing.close);
      await expectLater(
        watchRide(missing, 'bike'),
        emitsInOrder([emitsError(isStateError), emitsDone]),
      );
      await watchRide(client, 'bike').listen(null).cancel();
      client.close();
      await expectLater(
        watchRide(client, 'bike'),
        emitsInOrder([emitsError(isStateError), emitsDone]),
      );
      expect(server.reads, isEmpty);
      expect(server.feeds.single.events.hasListener, isFalse);
    },
  );

  test('immediate completion and failure skip the initial query', () async {
    for (final failed in [false, true]) {
      final transport = GraphQLSubscriptionTransport.fromCallback(
        (payload, {required onQueued}) => failed
            ? Stream<Json>.error(StateError('rejected'))
            : const Stream<Json>.empty(),
      );
      final other = GraphQLClient(server, subscriptionTransport: transport);
      addTearDown(other.close);
      await expectLater(
        watchRide(other, 'bike'),
        emitsInOrder([
          if (failed) emitsError(isA<GraphQLTransportException>()),
          emitsDone,
        ]),
      );
    }
    await _flush();
    expect(server.reads, isEmpty);
  });

  test('initial pause and early reconnects share the first read', () async {
    final paused = watchRide(client, 'bike').listen(values.add)..pause();
    addTearDown(paused.cancel);
    server.feeds.single.request.notifyResubscribed();
    await _flush();
    expect(server.reads, isEmpty);
    paused.resume();
    await _flush();
    server.replies.single.complete(_data(1, 21));
    await _flush();
    expect(server.reads, hasLength(1));
    expect(values.single.speed!.value, 21);
  });

  for (final failRead in [false, true]) {
    test(
      'first cancels a queued retry after ${failRead ? "failure" : "data"}',
      () async {
        final first = watchRide(client, 'bike').first;
        await _flush();
        server.feeds.single.request.notifyResubscribed();
        if (failRead) {
          server.replies.single.completeError(StateError('offline'));
          await expectLater(first, throwsA(isA<GraphQLTransportException>()));
        } else {
          server.replies.single.complete(_data(1, 20));
          expect((await first).speed!.value, 20);
        }
        await _flush();
        expect(server.reads, hasLength(1));
        expect(server.feeds.single.events.hasListener, isFalse);
      },
    );
  }

  test('a throwing merge preserves state for the next event', () async {
    final failure = StateError('Cannot merge');
    final stream = client.subscribeWithSnapshot(
      const WatchReadings(rideId: 'bike'),
      snapshot: const GetReadings(rideId: 'bike'),
      initial: 1,
      mergeEvent: (current, data) => current + data.readings.speed!.value,
      mergeSnapshot: (current, data) => throw failure,
    );
    final seen = expectLater(
      stream,
      emitsInOrder([emitsError(same(failure)), 5, emitsDone]),
    );
    await _flush();
    server.replies.single.complete(_data(1, 9));
    await _flush();
    server.feeds.single.events.add(_data(2, 4));
    await server.feeds.single.events.close();
    await seen;
  });
}
