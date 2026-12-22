import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

void main() {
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

  test('cancel waits for upstream cleanup even with an idle source', () async {
    final cleanup = Completer<void>();
    final input = StreamController<Map<String, Object?>>(
      onCancel: () => cleanup.future,
    );
    final client = _client(_Transport((_) => input.stream));
    final sub = client.subscribe(_Watch()).listen(null);
    expect(input.hasListener, isTrue);
    sub.pause();
    expect(input.isPaused, isTrue);
    sub.resume();
    final pending = sub.cancel();
    expect(input.hasListener, isFalse);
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
