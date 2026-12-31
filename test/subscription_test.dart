import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

void main() {
  test(
    'paused listener discards buffered data and errors after sign-out',
    () async {
      for (final failStream in [false, true]) {
        final source = StreamController<Map<String, Object?>>(sync: true);
        final client = _client(_Transport((_) => source.stream));
        final done = Completer<void>();
        final seen = <Object>[];
        final listener = client
            .subscribeRaw('subscription { value }')
            .listen(seen.add, onError: seen.add, onDone: done.complete);
        expect(client.isClosed, isFalse);
        source.add({
          'data': {'value': 'old session'},
        });
        if (failStream) source.addError(Exception('old session'));
        listener.pause();
        client.close();
        expect(client.isClosed, isTrue);
        listener.resume();
        await done.future;
        expect(seen, isEmpty);
        expect(source.hasListener, isFalse);
        await source.close();
      }
    },
  );

  test(
    'callback adapter forwards the raw request and owns its stream',
    () async {
      final source = StreamController<Map<String, Object?>>();
      final cleanup = Completer<void>();
      source.onCancel = () => cleanup.future;
      late void Function() queued;
      var started = false;
      var repeats = 0;
      const document = 'subscription { value }';
      final client = _client(
        GraphQLSubscriptionTransport.fromCallback((
          payload, {
          required onQueued,
        }) {
          started = true;
          expect(payload, {
            'query': document,
            'variables': {'filter': null},
          });
          queued = onQueued;
          onQueued();
          return source.stream;
        }),
      );
      final stream = client.subscribeRaw(
        document,
        variables: {'filter': null},
        onResubscribe: () => repeats++,
      );
      expect(started, isFalse);
      final listener = stream.listen(null);
      expect(repeats, 0);
      listener.pause();
      expect(source.isPaused, isTrue);
      queued();
      queued();
      expect(repeats, 2);
      listener.resume();
      expect(source.isPaused, isFalse);
      final done = listener.cancel();
      expect(source.hasListener, isFalse);
      queued();
      expect(repeats, 2);
      cleanup.complete();
      await done;
    },
  );

  test(
    'callback adapter keeps strict response and terminal error handling',
    () async {
      for (final startupFailure in [true, false]) {
        late void Function() queued;
        final client = _client(
          GraphQLSubscriptionTransport.fromCallback((_, {required onQueued}) {
            queued = onQueued;
            if (startupFailure) throw StateError('link failed');
            return Stream.value({
              'data': {'value': 1},
              'errors': null,
            });
          }),
        );
        final events = client.subscribe(
          _Watch(),
          onResubscribe: () => fail('late signal'),
        );
        await expectLater(
          events,
          emitsInOrder([
            emitsError(
              startupFailure
                  ? isA<GraphQLTransportException>()
                  : isA<GraphQLProtocolException>(),
            ),
            emitsDone,
          ]),
        );
        queued();
        queued();
      }
    },
  );

  test(
    'starts lazily, decodes multiple events and preserves partial results',
    () async {
      final transport = _Transport((request) {
        expect(request.toJson(), {
          'query': _Watch().document,
          'operationName': 'Watch',
          'variables': {'id': '42'},
        });
        return Stream.fromIterable([
          {
            'data': {'value': 1},
            'errors': [
              {
                'message': 'Partial',
                'path': ['value'],
              },
            ],
            'extensions': {'version': 3},
          },
          {
            'data': {'value': 2},
          },
          {
            'data': null,
            'errors': [
              {'message': 'Unavailable'},
            ],
          },
        ]);
      });
      final client = GraphQLClient(transport, subscriptionTransport: transport);
      addTearDown(client.close);
      final stream = client.subscribe(_Watch());
      expect(transport.starts, 0);
      expect(_Watch(), isNot(isA<Operation<int>>()));

      final events = await stream.toList();
      expect(transport.starts, 1);
      expect(events.map((event) => event.data), [1, 2, null]);
      expect(events.map((event) => event.isPartial), [true, false, false]);
      final mapped = events.first.mapData((value) => 'Item $value');
      expect(mapped.data, 'Item 1');
      expect(mapped.errors.single.message, 'Partial');
      expect(mapped.extensions, {'version': 3});
      expect(events.first.errors.single.path, ['value']);
      expect(events.first.extensions, {'version': 3});
      expect(events.last.errors.single.message, 'Unavailable');
      expect((await client.executeRaw('{ value }')).data, {'value': 10});
    },
  );

  test(
    'passes raw documents and snapshots variables before listening',
    () async {
      final transport = _Transport((request) {
        expect(request.toJson(), {
          'query': 'subscription { value }',
          'variables': {'id': null},
        });
        return Stream.value({
          'data': {'value': 4},
        });
      });
      final client = _client(transport);
      final variables = <String, Object?>{'id': null};
      final stream = client.subscribeRaw(
        'subscription { value }',
        variables: variables,
      );
      variables.clear();
      expect((await stream.single).data, {'value': 4});
    },
  );

  test(
    'missing transport or listening after close produces a state error',
    () async {
      final client = GraphQLClient.http(Uri.parse('https://example.test'));
      addTearDown(client.close);
      await expectLater(
        client.subscribe(_Watch()),
        emitsError(isA<StateError>()),
      );

      final transport = _Transport((_) => throw StateError('Unexpected start'));
      final configured = _client(transport);
      final stream = configured.subscribe(_Watch());
      configured.close();
      await expectLater(stream, emitsError(isA<StateError>()));
      expect(transport.starts, 0);
    },
  );

  test('repeat notifications belong to the listener, even for identical operations', () async {
    final requests = <GraphQLRequest>[];
    final sources = <StreamController<Map<String, Object?>>>[];
    final client = _client(
      _Transport((request) {
        requests.add(request);
        final source = StreamController<Map<String, Object?>>();
        sources.add(source);
        return source.stream;
      }),
    );
    final notifications = <String>[];
    final watch = _Watch();
    final first = client.subscribe(
      watch,
      onResubscribe: () => notifications.add('first'),
    );
    final second = client.subscribeRaw(
      watch.document,
      operationName: watch.operationName,
      variables: watch.variables,
      onResubscribe: () => notifications.add('second'),
    );
    expect(requests, isEmpty);
    final listener = first.listen(null);
    final events = second.toList();
    expect(requests.first.toJson(), requests.last.toJson());
    expect(
      requests.first.toJson().keys,
      unorderedEquals(['query', 'operationName', 'variables']),
    );
    requests.last.notifyResubscribed();
    requests.first.notifyResubscribed();
    expect(notifications, ['second', 'first']);
    await listener.cancel();
    requests.first.notifyResubscribed();
    requests.last.notifyResubscribed();
    await sources.last.close();
    expect(await events, isEmpty);
    requests.last.notifyResubscribed();
    expect(notifications, ['second', 'first', 'second']);
    await sources.first.close();
  });

  test(
    'listener callback failures go to its zone and leave typed data flowing',
    () async {
      late GraphQLRequest request;
      final source = StreamController<Map<String, Object?>>();
      final client = _client(
        _Transport((value) {
          request = value;
          return source.stream;
        }),
      );
      final failure = StateError('refresh failed');
      final errors = <Object>[];
      final stream = client.subscribe(
        _Watch(),
        onResubscribe: () => throw failure,
      );
      final result = runZonedGuarded(
        () => stream.single,
        (error, _) => errors.add(error),
      )!;
      request.notifyResubscribed();
      expect(errors, [same(failure)]);
      source.add({
        'data': {'value': 12},
      });
      await source.close();
      expect((await result).data, 12);
    },
  );

  test('a terminal stream error detaches the callback', () async {
    late GraphQLRequest request;
    final client = _client(
      _Transport((value) {
        request = value;
        return Stream.error(StateError('disconnected'));
      }),
    );
    var calls = 0;
    final events = client.subscribe(_Watch(), onResubscribe: () => calls++);
    await expectLater(
      events,
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
    request.notifyResubscribed();
    expect(calls, 0);
  });

  test(
    'closing the client disables all listeners before transport cleanup',
    () async {
      final requests = <GraphQLRequest>[];
      final transport = _Transport((request) {
        requests.add(request);
        return StreamController<Map<String, Object?>>(
          onCancel: () {
            for (final other in requests) {
              other.notifyResubscribed();
            }
          },
        ).stream;
      });
      final client = _client(transport);
      var calls = 0;
      final listeners = [
        for (var i = 0; i < 2; i++)
          client.subscribe(_Watch(), onResubscribe: () => calls++).toList(),
      ];
      expect(requests, hasLength(2));
      client.close();
      await Future.wait(listeners);
      expect(calls, 0);
    },
  );

  test('cancel waits for upstream cleanup even with an idle source', () async {
    final cleanup = Completer<void>();
    late GraphQLRequest saved;
    var calls = 0;
    final input = StreamController<Map<String, Object?>>(
      onCancel: () => cleanup.future,
    );
    final client = _client(
      _Transport((request) {
        saved = request;
        return input.stream;
      }),
    );
    final sub = client
        .subscribe(_Watch(), onResubscribe: () => calls++)
        .listen(null);
    expect(input.hasListener, isTrue);
    sub.pause();
    expect(input.isPaused, isTrue);
    sub.resume();
    final pending = sub.cancel();
    expect(input.hasListener, isFalse);
    saved.notifyResubscribed();
    expect(calls, 0);
    cleanup.complete();
    await pending;
  });

  test(
    'client close stops all its streams and leaves shared transport usable',
    () async {
      final sources = <StreamController<Map<String, Object?>>>[];
      final transport = _Transport((_) {
        final source = StreamController<Map<String, Object?>>();
        sources.add(source);
        return source.stream;
      });
      final first = _client(transport);
      final second = _client(transport);
      final one = first.subscribe(_Watch()).toList();
      final two = first.subscribeRaw('subscription { value }').toList();
      final three = second.subscribe(_Watch()).first;
      first.close();
      first.close();
      expect(await one, isEmpty);
      expect(await two, isEmpty);
      expect(sources.map((source) => source.hasListener), [false, false, true]);
      sources.last.add({
        'data': {'value': 12},
      });
      expect((await three).data, 12);
      expect(sources.last.hasListener, isFalse);
    },
  );

  test(
    'an invalid scalar fails on the stream before opening a socket',
    () async {
      final transport = _Transport((_) => throw StateError('Unexpected start'));
      final failure = FormatException('private input');
      final events = _client(transport).subscribe(_InvalidWatch(failure));
      await expectLater(
        events,
        emitsInOrder([
          emitsError(
            isA<GraphQLProtocolException>()
                .having(
                  (e) => e.requestStage,
                  'stage',
                  GraphQLRequestStage.beforeSend,
                )
                .having((e) => e.cause, 'cause', same(failure))
                .having(
                  (e) => e.toString(),
                  'message',
                  isNot(contains('private input')),
                ),
          ),
          emitsDone,
        ]),
      );
      expect(transport.starts, 0);
    },
  );

  test(
    'malformed response and decoder failures terminate the source',
    () async {
      for (final event in <Map<String, Object?>>[
        {},
        {'data': []},
        {
          'data': {'value': 'wrong type'},
        },
        {'errors': []},
      ]) {
        final input = StreamController<Map<String, Object?>>();
        final client = _client(_Transport((_) => input.stream));
        input.add(event);
        input.add({
          'data': {'value': 1},
        });
        await expectLater(
          client.subscribe(_Watch()),
          emitsInOrder([
            emitsError(
              isA<GraphQLProtocolException>().having(
                (error) => error.requestStage,
                'stage',
                GraphQLRequestStage.response,
              ),
            ),
            emitsDone,
          ]),
        );
        expect(input.hasListener, isFalse);
      }
    },
  );

  test(
    'reports startup and stream failures without exposing a cause',
    () async {
      for (final transport in [
        _Transport((_) => throw StateError('secret')),
        _Transport((_) => Stream.error(StateError('secret'))),
      ]) {
        await expectLater(
          _client(transport).subscribe(_Watch()),
          emitsInOrder([
            emitsError(
              isA<GraphQLTransportException>().having(
                (error) => error.toString(),
                'message',
                isNot(contains('secret')),
              ),
            ),
            emitsDone,
          ]),
        );
      }
      const error = GraphQLProtocolException('Malformed event');
      await expectLater(
        _client(_Transport((_) => Stream.error(error))).subscribe(_Watch()),
        emitsError(same(error)),
      );
    },
  );
}

GraphQLClient _client(GraphQLSubscriptionTransport transport) {
  final client = GraphQLClient.http(
    Uri.parse('https://example.test/graphql'),
    subscriptionTransport: transport,
  );
  addTearDown(client.close);
  return client;
}

final class _Watch implements Subscription<int> {
  @override
  String get document => r'subscription Watch($id: ID!) { value(id: $id) }';

  @override
  String get operationName => 'Watch';

  @override
  Map<String, Object?> get variables => {'id': '42'};

  @override
  int decode(Map<String, Object?> data) => data['value'] as int;
}

final class _InvalidWatch(this.failure) extends _Watch {
  final FormatException failure;
  @override
  Map<String, Object?> get variables => throw failure;
}

final class _Transport
    implements GraphQLSubscriptionTransport, GraphQLTransport {
  _Transport(this._subscribe);

  final Stream<Map<String, Object?>> Function(GraphQLRequest) _subscribe;
  int starts = 0;

  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) {
    starts++;
    return _subscribe(request);
  }

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async => {
    'data': {'value': 10},
  };
}
