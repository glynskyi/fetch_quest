import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

void main() {
  final endpoint = Uri.parse('wss://example.test/graphql');
  const document = 'subscription { value }';

  for (final shared in [true, false]) {
    test(
      'close ends pending streams and rejects reuse (shareConnection: $shared)',
      () async {
        final lookups = <Completer<Map<String, Object?>>>[];
        final transport = WebSocketSubscriptionTransport(
          endpoint,
          shareConnection: shared,
          connectionParams: () {
            final lookup = Completer<Map<String, Object?>>();
            lookups.add(lookup);
            return lookup.future;
          },
        );
        final deferred = transport.subscribe(GraphQLRequest(document));
        final streams = [
          for (var i = 0; i < 2; i++)
            transport.subscribe(GraphQLRequest(document)).toList(),
        ];
        expect(lookups, hasLength(shared ? 1 : 2));
        final closing = transport.close();
        expect(transport.close(), same(closing));
        final rejected = emitsInOrder([
          emitsError(isA<GraphQLTransportException>()),
          emitsDone,
        ]);
        await expectLater(deferred, rejected);
        await closing;
        expect(await Future.wait(streams), everyElement(isEmpty));
        for (final lookup in lookups) {
          lookup.completeError(StateError('Previous account'));
        }
        await expectLater(
          transport.subscribe(GraphQLRequest(document)),
          rejected,
        );
        expect(lookups, hasLength(shared ? 1 : 2));
      },
    );
  }

  test('closing before first listen skips credentials', () async {
    final transport = WebSocketSubscriptionTransport(
      endpoint,
      shareConnection: true,
      connectionParams: () => fail('Unexpected credential lookup'),
    );
    final client = GraphQLClient.http(
      Uri.parse('https://example.test'),
      subscriptionTransport: transport,
    );
    addTearDown(client.close);
    final deferred = client.subscribeRaw(document);
    await transport.close();
    await expectLater(
      deferred,
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
  });

  test(
    'only concurrent listeners on the same transport share credentials',
    () async {
      final lookups = <Completer<Map<String, Object?>>>[];
      WebSocketSubscriptionTransport transport({bool shared = true}) =>
          WebSocketSubscriptionTransport(
            endpoint,
            shareConnection: shared,
            connectionParams: () {
              final lookup = Completer<Map<String, Object?>>();
              lookups.add(lookup);
              return lookup.future;
            },
          );

      final shared = transport();
      final other = transport();
      final dedicated = transport(shared: false);
      final deferred = shared.subscribe(GraphQLRequest(document));
      expect(lookups, isEmpty);
      final listeners = [
        for (final instance in [shared, shared, other, dedicated, dedicated])
          instance.subscribe(GraphQLRequest(document)).listen(null),
      ];
      expect(lookups, hasLength(4));
      for (final listener in listeners) {
        await listener.cancel();
      }
      // A stream created earlier joins only when listened to.
      await deferred.listen(null).cancel();
      expect(lookups, hasLength(5));
      for (final lookup in lookups) {
        lookup.completeError(StateError('Cancelled'));
      }
      await Future<void>.delayed(Duration.zero);
    },
  );

  test(
    'one failed credential lookup ends all remaining listeners once',
    () async {
      final lookup = Completer<Map<String, Object?>>();
      var attempts = 0;
      final transport = WebSocketSubscriptionTransport(
        endpoint,
        shareConnection: true,
        reconnectDelays: [Duration.zero],
        connectionParams: () {
          attempts++;
          return lookup.future;
        },
      );
      final cancelled = transport
          .subscribe(GraphQLRequest(document))
          .listen(null);
      final cause = StateError('Signed out');
      final checks = [
        for (var i = 0; i < 2; i++)
          expectLater(
            transport.subscribe(GraphQLRequest(document)),
            emitsInOrder([
              emitsError(
                isA<GraphQLTransportException>().having(
                  (error) => error.cause,
                  'cause',
                  same(cause),
                ),
              ),
              emitsDone,
            ]),
          ),
      ];
      await cancelled.cancel();
      lookup.completeError(cause);
      await Future.wait(checks);
      expect(attempts, 1);
    },
  );
}
