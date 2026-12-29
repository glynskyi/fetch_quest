@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import 'support/web_socket_server.dart';

const _document = 'subscription { value }';

final class _ConnectionParam(final void Function() onEncode) {
  String toJson() {
    onEncode();
    return 'fixture';
  }
}

extension on SocketPeer {
  Future<String> readId() async {
    final frame = await read();
    expect(frame['type'], 'subscribe');
    return frame['id'] as String;
  }

  void next(String id, int value) => send({
    'id': id,
    'type': 'next',
    'payload': {
      'data': {'value': value},
    },
  });

  void complete(String id) => send({'id': id, 'type': 'complete'});
}

void main() {
  test(
    'identical documents have independent results and terminal frames',
    () async {
      final server = await LoopbackServer.bind();
      final client = server.client(shareConnection: true);
      final first = client.subscribeRaw(_document).toList();
      final peer = await server.peer;
      expect(await peer.read(), {'type': 'connection_init'});
      final second = client.subscribeRaw(_document).toList();
      peer.send({'type': 'connection_ack'});
      final a = await peer.readId();
      final b = await peer.readId();
      expect(a, isNot(b));
      peer.next(b, 2);
      peer.next(a, 1);
      peer.send({
        'type': 'error',
        'id': a,
        'payload': [
          {'message': 'Denied'},
        ],
      });
      final results = await first;
      expect(results.first.data?['value'], 1);
      expect(results.last.errors.single.message, 'Denied');

      final third = client.subscribeRaw(_document).single;
      final c = await peer.readId();
      expect({a, b, c}, hasLength(3));
      peer.next(a, 99);
      peer.complete(a);
      peer.next(c, 3);
      peer.complete(c);
      expect((await third).data?['value'], 3);
      peer.next(b, 4);
      peer.complete(b);
      expect((await second).map((r) => r.data?['value']), [2, 4]);
      await peer.expectClosed(1000);
      expect(server.attempts, 1);
    },
  );

  test(
    'closing one client detaches only its listeners, even during pause',
    () async {
      final server = await LoopbackServer.bind();
      final transport = WebSocketSubscriptionTransport(
        server.endpoint,
        shareConnection: true,
      );
      GraphQLClient client() {
        final result = GraphQLClient.http(
          Uri.parse('https://example.test'),
          subscriptionTransport: transport,
        );
        addTearDown(result.close);
        return result;
      }

      final left = client();
      final right = client();
      final paused = left.subscribeRaw(_document).listen(null)..pause();
      final active = right.subscribeRaw(_document).first;
      final peer = await server.peer;
      final a = await peer.acknowledge();
      final b = await peer.readId();
      peer.next(a, 1);
      peer.send({'type': 'ping'});
      expect(await peer.read(), {'type': 'pong'});
      left.close();
      expect(await peer.read(), {'id': a, 'type': 'complete'});
      await paused.cancel();
      peer.next(a, 2);
      peer.next(b, 3);
      expect((await active).data?['value'], 3);
      expect(await peer.read(), {'id': b, 'type': 'complete'});
      await peer.expectClosed(1000);

      final fresh = right.subscribeRaw(_document).toList();
      final next = await server.peer;
      next.complete(await next.acknowledge());
      expect(await fresh, isEmpty);
      await next.expectClosed(1000);
      expect(server.attempts, 2);
    },
  );

  test(
    'canceling the last listener while encoding params skips the upgrade',
    () async {
      var attempts = 0;
      final cancelled = Completer<void>();
      late StreamSubscription<void> listener;
      final transport = WebSocketSubscriptionTransport(
        Uri.parse('ws://127.0.0.1/graphql'),
        shareConnection: true,
        connectionParams: () => {
          'value': _ConnectionParam(
            () => cancelled.complete(listener.cancel()),
          ),
        },
      );
      await HttpOverrides.runZoned(
        () {
          listener = transport
              .subscribe(GraphQLRequest(_document))
              .listen(null);
          return cancelled.future;
        },
        createHttpClient: (_) {
          attempts++;
          throw StateError('Unexpected WebSocket upgrade');
        },
      );
      expect(attempts, 0);
    },
  );

  test(
    'cancel before acknowledgement drops only the unsent operation',
    () async {
      final server = await LoopbackServer.bind();
      final client = server.client(shareConnection: true);
      final a = client.subscribeRaw(_document).listen(null);
      final b = client.subscribeRaw(_document).listen(null);
      final peer = await server.peer;
      await peer.read();
      await a.cancel();
      peer.send({'type': 'connection_ack'});
      final id = await peer.readId();
      await b.cancel();
      expect(await peer.read(), {'id': id, 'type': 'complete'});
      await peer.expectClosed(1000);
    },
  );

  test(
    'bad variables and bad GraphQL data leave sibling listeners running',
    () async {
      final server = await LoopbackServer.bind();
      final client = server.client(shareConnection: true);
      final protocolError = emitsInOrder([
        emitsError(isA<GraphQLProtocolException>()),
        emitsDone,
      ]);
      final bad = expectLater(
        client.subscribeRaw(_document, variables: {'id': Object()}),
        protocolError,
      );
      final good = client.subscribeRaw(_document).single;
      final peer = await server.peer;
      final id = await peer.acknowledge();
      await bad;
      final invalid = expectLater(
        client.subscribeRaw(_document),
        protocolError,
      );
      final other = await peer.readId();
      peer.send({
        'id': other,
        'type': 'next',
        'payload': {'data': 42},
      });
      await invalid;
      expect(await peer.read(), {'id': other, 'type': 'complete'});
      peer.next(id, 4);
      peer.complete(id);
      expect((await good).data?['value'], 4);
      await peer.expectClosed(1000);
    },
  );

  test('one reconnect refreshes auth and repeats only active sends', () async {
    final server = await LoopbackServer.bind();
    final refreshing = Completer<void>();
    final refreshed = Completer<Map<String, String>>();
    var upgrades = 0;
    var params = 0;
    final notices = <String>[];
    final client = server.client(
      shareConnection: true,
      upgradeHeaders: () {
        if (++upgrades == 1) return {'Authorization': 'old'};
        refreshing.complete();
        return refreshed.future;
      },
      connectionParams: () => {'token': ++params},
      reconnectDelays: [Duration.zero],
      onResubscribe: (_) => notices.add('transport'),
    );
    Stream<GraphQLResult<Map<String, Object?>>> watch(String name) =>
        client.subscribeRaw(_document, onResubscribe: () => notices.add(name));

    final first = watch('first').toList();
    final cancelled = watch('cancelled').listen(null);
    final second = watch('second').toList();
    final peer = await server.peer;
    expect(peer.authorization, 'old');
    expect((await peer.read())['payload'], {'token': 1});
    peer.send({'type': 'connection_ack'});
    final a = await peer.readId();
    await peer.readId();
    final b = await peer.readId();
    await peer.socket.close(1001);
    await refreshing.future;
    await cancelled.cancel();
    final joined = watch('joined').toList();
    refreshed.complete({'Authorization': 'new'});

    final retry = await server.peer;
    expect(retry.authorization, 'new');
    expect((await retry.read())['payload'], {'token': 2});
    retry.send({'type': 'connection_ack'});
    expect(await retry.readId(), a);
    expect(await retry.readId(), b);
    final c = await retry.readId();
    expect(notices, ['transport', 'first', 'transport', 'second']);
    retry.complete(c);
    retry.complete(b);
    retry.complete(a);
    await Future.wait([first, second, joined]);
    await retry.expectClosed(1000);
    expect(server.attempts, 2);
  });

  test(
    'a resubscribe callback can cancel a sibling before its repeat send',
    () async {
      final server = await LoopbackServer.bind();
      final client = server.client(
        shareConnection: true,
        reconnectDelays: [Duration.zero],
      );
      late StreamSubscription<void> sibling;
      final first = client
          .subscribeRaw(
            _document,
            onResubscribe: () => unawaited(sibling.cancel()),
          )
          .toList();
      sibling = client
          .subscribeRaw(
            _document,
            onResubscribe: () => fail('Cancelled before resend'),
          )
          .listen(null);
      final peer = await server.peer;
      await peer.acknowledge();
      await peer.readId();
      await peer.socket.close(1011);
      final retry = await server.peer;
      retry.complete(await retry.acknowledge());
      await first;
      await retry.expectClosed(1000);
    },
  );

  test(
    'retry waits while all listeners pause and resumes for a new one',
    () async {
      final server = await LoopbackServer.bind();
      final client = server.client(
        shareConnection: true,
        reconnectDelays: [Duration.zero],
      );
      final buffered = <int>[];
      final repeated = Completer<void>();
      final paused =
          client
              .subscribeRaw(_document, onResubscribe: repeated.complete)
              .listen((result) => buffered.add(result.data!['value'] as int))
            ..pause();
      final peer = await server.peer;
      final a = await peer.acknowledge();
      await peer.socket.close(1001);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(server.attempts, 1);
      final active = client.subscribeRaw(_document).single;
      final retry = await server.peer;
      expect(await retry.acknowledge(), a);
      await repeated.future;
      final b = await retry.readId();
      retry.next(a, 2);
      retry.next(b, 3);
      retry.complete(b);
      expect((await active).data?['value'], 3);
      expect(buffered, isEmpty);
      retry.complete(a);
      await retry.expectClosed(1000);
      final done = paused.asFuture<void>();
      paused.resume();
      await done;
      expect(buffered, [2]);
    },
  );

  test('a late joiner shares the remaining retry budget', () async {
    final server = await LoopbackServer.bind();
    final client = server.client(
      shareConnection: true,
      reconnectDelays: [Duration.zero],
    );
    Future<void> checkFailure() => expectLater(
      client.subscribeRaw(_document),
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>().having(
            (e) => e.closeCode,
            'code',
            1001,
          ),
        ),
        emitsDone,
      ]),
    );
    final first = checkFailure();
    final peer = await server.peer;
    await peer.acknowledge();
    await peer.socket.close(1001);
    final retry = await server.peer;
    await retry.acknowledge();
    final joined = checkFailure();
    await retry.readId();
    await retry.socket.close(1001);
    await Future.wait([first, joined]);
    expect(server.attempts, 2);
  });

  test('one acknowledgement timeout fails both waiting operations', () async {
    final server = await LoopbackServer.bind();
    final client = server.client(
      shareConnection: true,
      ackTimeout: const Duration(milliseconds: 100),
      reconnectDelays: [Duration.zero],
    );
    final checks = [
      for (var i = 0; i < 2; i++)
        expectLater(
          client.subscribeRaw(_document),
          emitsInOrder([
            emitsError(
              isA<GraphQLTransportException>().having(
                (e) => e.cause,
                'cause',
                isA<TimeoutException>(),
              ),
            ),
            emitsDone,
          ]),
        ),
    ];
    final peer = await server.peer;
    expect(await peer.read(), {'type': 'connection_init'});
    await peer.expectClosed(4504);
    await Future.wait(checks);
    expect(server.attempts, 1);
  });

  for (final malformed in [true, false]) {
    test(
      'a shared ${malformed ? "protocol" : "transport"} failure ends all streams once',
      () async {
        final server = await LoopbackServer.bind();
        final client = server.client(
          shareConnection: true,
          reconnectDelays: [Duration.zero],
        );
        final error = malformed
            ? isA<GraphQLProtocolException>()
            : isA<GraphQLTransportException>().having(
                (e) => e.closeCode,
                'code',
                4403,
              );
        final checks = [
          for (var i = 0; i < 2; i++)
            expectLater(
              client.subscribeRaw(_document),
              emitsInOrder([emitsError(error), emitsDone]),
            ),
        ];
        final peer = await server.peer;
        await peer.acknowledge();
        await peer.readId();
        if (malformed) {
          peer.send({'type': 'next', 'id': 42});
          await peer.expectClosed(4400);
        } else {
          await peer.socket.close(4403);
        }
        await Future.wait(checks);
        expect(server.attempts, 1);
      },
    );
  }
}
