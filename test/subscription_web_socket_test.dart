@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/catalog.g.dart';

const _document = r'subscription Watch($id: ID!) { value(id: $id) }';
const _protocol = 'graphql-transport-ws';

void main() {
  test(
    'negotiates the protocol, answers pings and streams until complete',
    () async {
      final server = await _Server.bind();
      final client = server.client(
        connectionParams: () async => {'token': 'fresh'},
      );
      final results = client
          .subscribeRaw(
            _document,
            operationName: 'Watch',
            variables: {'id': '42'},
          )
          .toList();

      final peer = await server.peer;
      expect(await peer.read(), {
        'type': 'connection_init',
        'payload': {'token': 'fresh'},
      });
      peer.send({
        'type': 'ping',
        'payload': {'seq': 2},
      });
      expect(await peer.read(), {
        'type': 'pong',
        'payload': {'seq': 2},
      });
      peer.send({'type': 'pong'});
      peer.send({
        'type': 'connection_ack',
        'payload': {'server': 'ok'},
      });
      final request = await peer.read();
      final id = request['id'];
      expect(id, isA<String>());
      expect(request, {
        'type': 'subscribe',
        'id': id,
        'payload': {
          'query': _document,
          'operationName': 'Watch',
          'variables': {'id': '42'},
        },
      });

      for (final value in [1, 2]) {
        peer.send({
          'type': 'next',
          'id': id,
          'payload': {
            'data': {'value': value},
            'errors': [
              {'message': 'Partial'},
            ],
          },
        });
      }
      peer.send({'type': 'complete', 'id': id});
      final events = await results;
      expect(events.map((e) => e.data?['value']), [1, 2]);
      expect(events.last.errors.single.message, 'Partial');
      await peer.expectClosed(1000);
    },
  );

  test(
    'error frame delivers a final GraphQL result without waiting for complete',
    () async {
      final server = await _Server.bind();
      final result = server
          .client(reconnectDelays: [Duration.zero])
          .subscribeRaw(_document)
          .single;
      final peer = await server.peer;
      final id = await peer.acknowledge();
      peer.send({
        'type': 'error',
        'id': id,
        'payload': [
          {
            'message': 'Forbidden',
            'extensions': {'code': 'DENIED'},
          },
        ],
      });
      final event = await result;
      expect(event.data, isNull);
      expect(event.errors.single.extensions, {'code': 'DENIED'});
      await peer.expectClosed(1000);
    },
  );

  test(
    'allowSingleError preserves error details and ends the stream',
    () async {
      final server = await _Server.bind();
      final result = server
          .client(allowSingleError: true, reconnectDelays: [Duration.zero])
          .subscribeRaw(_document)
          .single;
      final peer = await server.peer;
      final id = await peer.acknowledge();
      peer.send({
        'type': 'error',
        'id': id,
        'payload': {
          'message': 'Forbidden',
          'path': ['books', 0, 'title'],
          'locations': [
            {'line': 1, 'column': 2},
          ],
          'extensions': {'code': 'DENIED'},
        },
      });
      final event = await result;
      expect(event.data, isNull);
      final error = event.errors.single;
      expect(error.message, 'Forbidden');
      expect(error.path, ['books', 0, 'title']);
      expect(error.locations!.single.column, 2);
      expect(error.extensions, {'code': 'DENIED'});
      await peer.expectClosed(1000);
      expect(server.attempts, 1);
    },
  );

  test('allowSingleError keeps error and next frame validation', () async {
    final server = await _Server.bind();
    final client = server.client(allowSingleError: true);
    for (final frame in <Map<String, Object?>>[
      {'type': 'error', 'payload': 'Forbidden'},
      {'type': 'error', 'payload': []},
      {
        'type': 'error',
        'payload': {'message': 42},
      },
      {
        'type': 'error',
        'payload': {
          'message': 'Invalid',
          'path': [-1],
        },
      },
      {
        'type': 'next',
        'payload': {
          'errors': {'message': 'Invalid'},
        },
      },
    ]) {
      final check = expectLater(
        client.subscribeRaw(_document),
        emitsInOrder([emitsError(isA<GraphQLProtocolException>()), emitsDone]),
      );
      final peer = await server.peer;
      final id = await peer.acknowledge();
      peer.send({'id': id, ...frame});
      await check;
    }
  });

  test('native pings retry a silent peer then exhaust the schedule', () async {
    final server = await _Server.bind();
    final client = server.client(
      pingInterval: const Duration(milliseconds: 150),
      reconnectDelays: [Duration.zero],
    );
    final check = expectLater(
      client.subscribeRaw(_document),
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>().having(
            (error) => error.closeCode,
            'code',
            WebSocketStatus.goingAway,
          ),
        ),
        emitsDone,
      ]),
    );
    final silent = <_Peer>[];
    for (var i = 0; i < 2; i++) {
      final peer = await server.peer;
      await peer.acknowledge();
      // Leave the server's StreamIterator paused after subscribe. Its native
      // socket stays open but stops reading and answering control pings.
      silent.add(peer);
    }
    await check;
    for (final peer in silent) {
      await peer.expectClosed(WebSocketStatus.goingAway);
    }
    expect(server.attempts, 2);
  });

  test('native pings keep a quiet paused subscription alive', () async {
    const interval = Duration(milliseconds: 150);
    final server = await _Server.bind();
    final listener = server
        .client(pingInterval: interval, resetRetriesAfter: interval)
        .subscribeRaw(_document)
        .listen(null);
    final peer = await server.peer;
    final id = await peer.acknowledge();
    listener.pause();
    // Keep reading so dart:io can answer control pings automatically.
    final complete = peer.read();
    await Future<void>.delayed(interval * 3);
    await listener.cancel();
    expect(await complete, {'type': 'complete', 'id': id});
    await peer.expectClosed(1000);
    expect(server.attempts, 1);
  });

  test('invalid intervals fail before either credential callback', () async {
    final server = await _Server.bind();
    for (final (option, value) in [
      ('pingInterval', Duration.zero),
      ('pingInterval', const Duration(milliseconds: -1)),
      ('pingInterval', const Duration(microseconds: 1)),
      ('resetRetriesAfter', Duration.zero),
      ('resetRetriesAfter', const Duration(milliseconds: -1)),
    ]) {
      final client = server.client(
        upgradeHeaders: () => fail('Unexpected header callback'),
        connectionParams: () => fail('Unexpected params callback'),
        pingInterval: option == 'pingInterval' ? value : null,
        resetRetriesAfter: option == 'resetRetriesAfter' ? value : null,
        reconnectDelays: [Duration.zero],
      );
      await expectLater(
        client.subscribeRaw(_document),
        emitsInOrder([
          emitsError(
            isA<GraphQLTransportException>().having(
              (error) => error.message,
              'message',
              contains(option),
            ),
          ),
          emitsDone,
        ]),
      );
    }
    expect(server.attempts, 0);
  });

  test(
    'repeating requires a final delay of at least one millisecond',
    () async {
      final server = await _Server.bind();
      for (final delays in const <List<Duration>>[
        [],
        [Duration.zero],
        [Duration(microseconds: 999)],
        [Duration(seconds: 1), Duration(milliseconds: -1)],
      ]) {
        final client = server.client(
          upgradeHeaders: () => fail('Unexpected header callback'),
          connectionParams: () => fail('Unexpected params callback'),
          reconnectDelays: delays,
          repeatLastReconnectDelay: true,
        );
        await expectLater(
          client.subscribeRaw(_document),
          emitsInOrder([
            emitsError(
              isA<GraphQLTransportException>().having(
                (error) => error.message,
                'message',
                contains('repeatLastReconnectDelay'),
              ),
            ),
            emitsDone,
          ]),
        );
      }
      expect(server.attempts, 0);
    },
  );

  test('cancellation sends complete even for an idle paused stream', () async {
    final server = await _Server.bind();
    final listener = server.client().subscribeRaw(_document).listen(null);
    final peer = await server.peer;
    final id = await peer.acknowledge();
    listener.pause();
    peer.send({'type': 'ping'});
    expect(await peer.read(), {'type': 'pong'});
    await listener.cancel();
    expect(await peer.read(), {'type': 'complete', 'id': id});
    await peer.expectClosed(1000);
  });

  test(
    'client close before acknowledgement closes without sending complete',
    () async {
      final server = await _Server.bind();
      final client = server.client();
      final events = client.subscribeRaw(_document).toList();
      final peer = await server.peer;
      expect(await peer.read(), {'type': 'connection_init'});
      client.close();
      expect(await events, isEmpty);
      await peer.expectClosed(1000);
    },
  );

  test('acknowledgement deadline expires on a silent connection', () async {
    final server = await _Server.bind();
    final client = server.client(ackTimeout: const Duration(milliseconds: 100));
    final check = expectLater(
      client.subscribeRaw(_document),
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>()
              .having(
                (e) => e.failureKind,
                'kind',
                GraphQLTransportFailureKind.timeout,
              )
              .having((e) => e.timeoutPhase, 'request phase', isNull),
        ),
        emitsDone,
      ]),
    );
    final peer = await server.peer;
    expect(await peer.read(), {'type': 'connection_init'});
    await check;
    await peer.expectClosed(4504);
  });

  test(
    'unexpected socket closure preserves code and hides server reason',
    () async {
      final server = await _Server.bind();
      final client = server.client(
        reconnectDelays: const [Duration(milliseconds: 5)],
        repeatLastReconnectDelay: true,
      );
      final check = expectLater(
        client.subscribeRaw(_document),
        emitsError(
          isA<GraphQLTransportException>()
              .having((error) => error.closeCode, 'code', 4403)
              .having(
                (error) => error.toString(),
                'message',
                isNot(contains('secret')),
              ),
        ),
      );
      final peer = await server.peer;
      await peer.read();
      await peer.socket.close(4403, 'secret');
      await check;
      expect(server.attempts, 1);
    },
  );

  test('rejects invalid messages and out-of-order results', () async {
    for (final frame in [
      'not JSON',
      '{"type":"next","id":"1","payload":{"data":null}}',
      '{"type":"connection_ack","payload":false}',
      '{"type":"ka"}',
    ]) {
      final server = await _Server.bind();
      final check = expectLater(
        server.client(reconnectDelays: [Duration.zero]).subscribeRaw(_document),
        emitsInOrder([emitsError(isA<GraphQLProtocolException>()), emitsDone]),
      );
      final peer = await server.peer;
      await peer.read();
      peer.socket.add(frame);
      await check;
      await peer.expectClosed(4400);
    }
  });

  test(
    'rejects duplicate acknowledgement and malformed operation messages',
    () async {
      for (final frame in <Map<String, Object?>>[
        {'type': 'connection_ack'},
        {'type': 'next', 'payload': false},
        {'type': 'error', 'payload': []},
        {
          'type': 'error',
          'payload': {'message': 'Forbidden'},
        },
        {'type': 'complete', 'id': 'unexpected'},
      ]) {
        final server = await _Server.bind();
        final check = expectLater(
          server.client().subscribeRaw(_document),
          emitsError(isA<GraphQLProtocolException>()),
        );
        final peer = await server.peer;
        final id = await peer.acknowledge();
        peer.send({'id': id, ...frame});
        await check;
        await peer.expectClosed(4400);
      }
    },
  );

  test('requires subprotocol agreement before sending credentials', () async {
    final server = await _Server.bind(negotiate: false);
    final client = server.client(connectionParams: () => {'token': 'private'});
    await expectLater(
      client.subscribeRaw(_document),
      emitsError(isA<GraphQLProtocolException>()),
    );
    await (await server.peer).expectClosed(4400);
  });

  test(
    'auth failures and invalid JSON parameters surface on the stream',
    () async {
      final server = await _Server.bind();
      final invalid = server.client(
        connectionParams: () => {'token': Object()},
      );
      final failed = server.client(
        connectionParams: () async => throw StateError('secret'),
      );
      await expectLater(
        invalid.subscribeRaw(_document),
        emitsError(isA<GraphQLProtocolException>()),
      );
      await expectLater(
        failed.subscribeRaw(_document),
        emitsError(isA<GraphQLTransportException>()),
      );
    },
  );

  test(
    'cancel does not wait for credentials or start a late subscription',
    () async {
      final credentials = Completer<Map<String, Object?>>();
      final server = await _Server.bind();
      final client = server.client(connectionParams: () => credentials.future);
      final listener = client.subscribeRaw(_document).listen(null);
      await listener.cancel();
      credentials.complete({'token': 'late'});
      await Future<void>.delayed(Duration.zero);
      expect(server.connected, isFalse);
    },
  );

  Future<void> switchAccounts({required bool failLookup}) async {
    final server = await _Server.bind();
    final started = Completer<void>();
    final release = Completer<void>();
    var staleLookups = 0;
    var staleParams = 0;
    const retryDelay = Duration(seconds: 3);
    final previous = server.client(
      upgradeHeaders: () async {
        if (++staleLookups == 1) started.complete();
        await release.future;
        if (failLookup) throw const SocketException('Old session expired');
        return {'Authorization': 'Bearer stale'};
      },
      connectionParams: () => {'lookup': ++staleParams},
      reconnectDelays: [retryDelay],
    );
    const variables = {'id': '42'};
    // Detect a scheduled retry without waiting for the delay to elapse.
    var retries = 0;
    final old = runZoned(
      () => previous
          .subscribeRaw(_document, variables: variables)
          .listen(
            (_) => fail('The previous account received an event'),
            onError: (Object _) =>
                fail('The previous account received an error'),
          ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration == retryDelay) retries++;
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
    await started.future;
    await old.cancel();
    previous.close();

    var currentLookups = 0;
    final current = server.client(
      upgradeHeaders: () async {
        currentLookups++;
        return {'Authorization': 'Bearer current'};
      },
    );
    final events = StreamIterator(
      current.subscribeRaw(_document, variables: variables),
    );
    addTearDown(events.cancel);
    final first = events.moveNext();
    final peer = await server.peer;
    expect(peer.authorization, 'Bearer current');
    final id = await peer.acknowledge();
    void send(int value) => peer.send({
      'type': 'next',
      'id': id,
      'payload': {
        'data': {'value': value},
      },
    });

    send(1);
    expect(await first, isTrue);
    expect(events.current.dataOrThrow['value'], 1);
    release.complete();
    send(2);
    expect(await events.moveNext(), isTrue);
    expect(events.current.dataOrThrow['value'], 2);
    await events.cancel();
    expect(await peer.read(), {'type': 'complete', 'id': id});
    await peer.expectClosed(1000);
    expect(retries, 0);
    expect(staleLookups, 1);
    expect(staleParams, 0);
    expect(currentLookups, 1);
    expect(server.attempts, 1);
  }

  test(
    'switch accounts while the first upgrade headers are pending',
    () => switchAccounts(failLookup: false),
  );
  test(
    'switch accounts before the cancelled header lookup throws',
    () => switchAccounts(failLookup: true),
  );

  for (final cancel in [true, false]) {
    final action = cancel ? 'cancellation' : 'timeout';
    test('handshake $action disconnects a silent TCP peer', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final incoming = server.first;
      final transport = WebSocketSubscriptionTransport(
        Uri.parse('ws://127.0.0.1:${server.port}'),
        connectTimeout: cancel
            ? const Duration(seconds: 10)
            : const Duration(milliseconds: 300),
      );
      final stream = transport.subscribe(GraphQLRequest(_document));
      final listener = cancel ? stream.listen(null) : null;
      final check = cancel
          ? null
          : expectLater(
              stream,
              emitsInOrder([
                emitsError(
                  isA<GraphQLTransportException>()
                      .having(
                        (e) => e.failureKind,
                        'kind',
                        GraphQLTransportFailureKind.timeout,
                      )
                      .having((e) => e.timeoutPhase, 'request phase', isNull),
                ),
                emitsDone,
              ]),
            );
      final peer = await incoming;
      addTearDown(peer.destroy);
      final messages = StreamIterator(peer);
      expect(await messages.moveNext(), isTrue);
      await listener?.cancel();
      await check;
      while (await messages.moveNext()) {
        // Drain any remaining fragments of the upgrade request until EOF.
      }
    });
  }

  test('invalid variables produce a protocol error before subscribe', () async {
    final server = await _Server.bind();
    final check = expectLater(
      server.client().subscribeRaw(_document, variables: {'id': Object()}),
      emitsError(isA<GraphQLProtocolException>()),
    );
    final peer = await server.peer;
    await peer.read();
    peer.send({'type': 'connection_ack'});
    await check;
    await peer.expectClosed(4400);
  });

  test('only repeated subscribe frames notify, even without events', () async {
    final server = await _Server.bind();
    final notices = <GraphQLRequest>[];
    final repeats = <int>[];
    final client = server.client(
      reconnectDelays: List.filled(4, Duration.zero),
      onResubscribe: notices.add,
    );
    final results = client
        .subscribeRaw(
          _document,
          operationName: 'Watch',
          variables: {'id': '42'},
          onResubscribe: () => repeats.add(notices.length),
        )
        .toList();

    final failed = await server.peer;
    await failed.read();
    await failed.socket.close(1001);
    final first = await server.peer;
    await first.acknowledge();
    expect(notices, isEmpty);
    expect(repeats, isEmpty);
    await first.socket.close(1001);

    final interrupted = await server.peer;
    await interrupted.read();
    await interrupted.socket.close(1011);
    final second = await server.peer;
    expect(notices, isEmpty);
    await second.acknowledge();
    expect(notices.single.operationName, 'Watch');
    expect(notices.single.document, _document);
    expect(notices.single.variables, {'id': '42'});
    await second.socket.close(1001);

    final third = await server.peer;
    final id = await third.acknowledge();
    expect(notices, hasLength(2));
    expect(notices.last, same(notices.first));
    third.send({'id': id, 'type': 'complete'});
    expect(await results, isEmpty);
    expect(notices, hasLength(2));
    expect(repeats, [1, 2]);
  });

  test(
    'one of two identical generated listeners reconnects before any event',
    () async {
      final server = await _Server.bind();
      final signals = <String>[];
      final client = server.client(
        reconnectDelays: [Duration.zero],
        onResubscribe: (request) => signals.add(request.operationName!),
      );
      const operation = WatchCatalog();
      Future<String> watch(String name) async {
        final response = await client
            .subscribe(operation, onResubscribe: () => signals.add(name))
            .single;
        return response.dataOrThrow.updated.id;
      }

      final shelf = watch('shelf');
      final first = await server.peer;
      await first.acknowledge();
      final search = watch('search');
      final second = await server.peer;
      final searchId = await second.acknowledge();
      expect(signals, isEmpty);
      await first.socket.close(WebSocketStatus.goingAway);
      final replacement = await server.peer;
      final shelfId = await replacement.acknowledge();
      expect(signals, ['WatchCatalog', 'shelf']);
      for (final (peer, id, author) in [
        (second, searchId, 'a'),
        (replacement, shelfId, 'b'),
      ]) {
        peer.send({
          'type': 'next',
          'id': id,
          'payload': {
            'data': {
              'updated': {'__typename': 'Author', 'id': author, 'name': 'Ada'},
            },
          },
        });
        peer.send({'type': 'complete', 'id': id});
      }
      expect(await search, 'a');
      expect(await shelf, 'b');
      expect(signals, ['WatchCatalog', 'shelf']);
    },
  );

  test(
    'only the reconnected listener refreshes on a shared transport',
    () async {
      final server = await _Server.bind();
      final client = server.client(reconnectDelays: [Duration.zero]);
      final refreshed = <String>[];
      Future<List<Object?>> watch(String screen) => client
          .subscribeRaw(
            _document,
            variables: {'id': '42'},
            onResubscribe: () => refreshed.add(screen),
          )
          .toList();
      final a = watch('a');
      final first = await server.peer;
      final id = await first.acknowledge();
      final b = watch('b');
      final second = await server.peer;
      await second.acknowledge();
      expect(refreshed, isEmpty);
      await second.socket.close(1001);
      final replacement = await server.peer;
      final nextId = await replacement.acknowledge();
      expect(refreshed, ['b']);
      replacement.send({'id': nextId, 'type': 'complete'});
      first.send({'id': id, 'type': 'complete'});
      expect(await a, isEmpty);
      expect(await b, isEmpty);
      expect(refreshed, ['b']);
    },
  );

  test('resubscribe observer errors reach the listener zone only', () async {
    final server = await _Server.bind();
    const error = FormatException('observer failed');
    final client = server.client(
      reconnectDelays: [Duration.zero],
      onResubscribe: (_) => throw error,
    );
    final errors = <Object>[];
    final stream = client.subscribeRaw(_document);
    final results = runZonedGuarded(
      stream.toList,
      (error, trace) => errors.add(error),
    )!;
    final first = await server.peer;
    await first.acknowledge();
    await first.socket.close(1001);
    final second = await server.peer;
    final id = await second.acknowledge();
    expect(errors, [same(error)]);
    second.send({
      'type': 'next',
      'id': id,
      'payload': {
        'data': {'value': 7},
      },
    });
    second.send({'type': 'complete', 'id': id});
    expect((await results).single.data, {'value': 7});
    expect(errors, [same(error)]);
  });

  test('the observer can close the client during resubscription', () async {
    final server = await _Server.bind();
    late final GraphQLClient client;
    client = server.client(
      reconnectDelays: [Duration.zero],
      onResubscribe: (_) => client.close(),
    );
    var localCalls = 0;
    final results = client
        .subscribeRaw(_document, onResubscribe: () => localCalls++)
        .toList();
    final first = await server.peer;
    await first.acknowledge();
    await first.socket.close(1001);
    final second = await server.peer;
    final id = await second.acknowledge();
    expect(await second.read(), {'id': id, 'type': 'complete'});
    await second.expectClosed(1000);
    expect(await results, isEmpty);
    expect(localCalls, 0);
    expect(server.attempts, 2);
  });

  test('an in-flight reconnect can notify while delivery is paused', () async {
    final server = await _Server.bind();
    var notifications = 0;
    final client = server.client(
      reconnectDelays: [Duration.zero],
      onResubscribe: (_) => notifications++,
    );
    final events = <Object?>[];
    final done = Completer<void>();
    final listener = client
        .subscribeRaw(_document)
        .listen(
          (event) => events.add(event.data?['value']),
          onDone: done.complete,
        );
    final first = await server.peer;
    await first.acknowledge();
    await first.socket.close(1001);
    final second = await server.peer;
    listener.pause();
    final id = await second.acknowledge();
    expect(notifications, 1);
    second.send({
      'type': 'next',
      'id': id,
      'payload': {
        'data': {'value': 8},
      },
    });
    second.send({'type': 'complete', 'id': id});
    await second.expectClosed(1000);
    expect(events, isEmpty);
    listener.resume();
    await done.future;
    expect(events, [8]);
    expect(notifications, 1);
  });

  test(
    'refreshes both credentials and reuses the request on repeated retries',
    () async {
      final server = await _Server.bind();
      var headers = 0;
      var params = 0;
      final client = server.client(
        upgradeHeaders: () async => {'Authorization': 'Bearer ${++headers}'},
        connectionParams: () async => {'token': ++params},
        reconnectDelays: const [Duration(milliseconds: 5)],
        repeatLastReconnectDelay: true,
      );
      const document = r'subscription Watch($ids: [ID!]!) { value(ids: $ids) }';
      final ids = ['42'];
      final results = client
          .subscribeRaw(
            document,
            operationName: 'Watch',
            variables: {'ids': ids},
          )
          .toList();

      for (final attempt in [1, 2, 3]) {
        final peer = await server.peer;
        expect(peer.authorization, 'Bearer $attempt');
        expect(await peer.read(), {
          'type': 'connection_init',
          'payload': {'token': attempt},
        });
        peer.send({'type': 'connection_ack'});
        final request = await peer.read();
        expect(request['type'], 'subscribe');
        expect(request['payload'], {
          'query': document,
          'operationName': 'Watch',
          'variables': {
            'ids': ['42'],
          },
        });
        peer.send({
          'id': request['id'],
          'type': 'next',
          'payload': {
            'data': {'value': attempt},
          },
        });
        if (attempt < 3) {
          ids.clear();
          await peer.socket.close(1001);
        } else {
          peer.send({'id': request['id'], 'type': 'complete'});
          await peer.expectClosed(1000);
        }
      }
      expect((await results).map((event) => event.data?['value']), [1, 2, 3]);
      expect(server.attempts, 3);
    },
  );

  test('repeats the last delay until a stable socket resets it', () async {
    final server = await _Server.bind();
    const first = Duration(minutes: 1);
    const last = Duration(minutes: 2);
    const threshold = Duration(milliseconds: 200);
    final delays = [first, last];
    final client = server.client(
      reconnectDelays: delays,
      repeatLastReconnectDelay: true,
      resetRetriesAfter: threshold,
    );
    final observed = <Duration>[];
    // Record the requested delays without waiting minutes for each attempt.
    final results = runZoned(
      () => client.subscribeRaw(_document).toList(),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration == first || duration == last) {
            observed.add(duration);
            duration = Duration.zero;
          }
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
    delays.clear();
    for (var i = 0; i < 4; i++) {
      final peer = await server.peer;
      await peer.acknowledge();
      await peer.socket.close(1001);
    }
    final stable = await server.peer;
    await stable.acknowledge();
    await Future<void>.delayed(threshold * 2);
    await stable.socket.close(1011);
    final recovered = await server.peer;
    final id = await recovered.acknowledge();
    recovered.send({'id': id, 'type': 'complete'});
    expect(await results, isEmpty);
    expect(observed, [first, last, last, last, first]);
  });

  test('a stable quiet subscription restores only its own budget', () async {
    final server = await _Server.bind();
    const threshold = Duration(milliseconds: 200);
    final delays = [Duration.zero];
    final resumed = <Object?>[];
    final client = server.client(
      reconnectDelays: delays,
      resetRetriesAfter: threshold,
      onResubscribe: (request) => resumed.add(request.variables['id']),
    );
    final results = client
        .subscribeRaw(_document, variables: {'id': 'a'})
        .toList();
    final first = await server.peer;
    await first.acknowledge();
    await first.socket.close(1001);
    final stable = await server.peer;
    await stable.acknowledge();

    final check = expectLater(
      client.subscribeRaw(_document, variables: {'id': 'b'}),
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
    final other = await server.peer;
    await other.acknowledge();
    expect(resumed, ['a']);
    await other.socket.close(1001);
    final unstable = await server.peer;
    expect(await unstable.read(), {'type': 'connection_init'});
    // Both sockets stay open. Only the first listener is subscribed.
    await Future<void>.delayed(threshold * 2);
    // The restored budget must come from the original schedule snapshot.
    delays.clear();
    await stable.socket.close(1001);
    final recovered = await server.peer;
    final id = await recovered.acknowledge();
    unstable.send({'type': 'connection_ack'});
    expect((await unstable.read())['type'], 'subscribe');
    await unstable.socket.close(1011);
    await check;
    recovered.send({'id': id, 'type': 'complete'});
    expect(await results, isEmpty);
    expect(server.attempts, 5);
    expect(resumed, ['a', 'a', 'b']);
  });

  for (final retries in [0, 2]) {
    test(
      'stops after $retries retries even after successful subscriptions',
      () async {
        final server = await _Server.bind();
        final client = retries == 0
            ? server.client()
            : server.client(
                reconnectDelays: List.filled(retries, Duration.zero),
              );
        final check = expectLater(
          client.subscribeRaw(_document),
          emitsInOrder([
            emitsError(
              isA<GraphQLTransportException>().having(
                (e) => e.closeCode,
                'code',
                1011,
              ),
            ),
            emitsDone,
          ]),
        );
        for (var i = 0; i <= retries; i++) {
          final peer = await server.peer;
          await peer.acknowledge();
          await peer.socket.close(1011);
        }
        await check;
        expect(server.attempts, retries + 1);
      },
    );
  }

  for (final closeClient in [true, false]) {
    test(
      '${closeClient ? "client close" : "cancel"} stops a repeated reconnect',
      () async {
        final server = await _Server.bind();
        const delay = Duration(minutes: 3);
        final backoff = Completer<Timer>();
        var resumed = 0;
        final client = server.client(
          reconnectDelays: [delay],
          repeatLastReconnectDelay: true,
          onResubscribe: (_) => resumed++,
        );
        var retries = 0;
        // Observe the actual backoff timer so cancellation cannot race socket EOF.
        final listener = runZoned(
          () => client.subscribeRaw(_document).listen(null),
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              if (duration == delay && ++retries == 1) {
                return parent.createTimer(zone, Duration.zero, callback);
              }
              final timer = parent.createTimer(zone, duration, callback);
              if (duration == delay) backoff.complete(timer);
              return timer;
            },
          ),
        );
        for (var i = 0; i < 2; i++) {
          final peer = await server.peer;
          await peer.acknowledge();
          await peer.socket.close(1001);
        }
        final timer = await backoff.future;
        expect(timer.isActive, isTrue);
        if (closeClient) {
          client.close();
        } else {
          await listener.cancel();
        }
        expect(timer.isActive, isFalse);
        expect(server.attempts, 2);
        expect(resumed, 1);
      },
    );
  }

  test('pausing defers a repeated reconnect until resume', () async {
    final server = await _Server.bind();
    var resumed = 0;
    final client = server.client(
      reconnectDelays: const [Duration(milliseconds: 5)],
      repeatLastReconnectDelay: true,
      onResubscribe: (_) => resumed++,
    );
    final listener = client.subscribeRaw(_document).listen(null);
    final first = await server.peer;
    await first.acknowledge();
    await first.socket.close(1001);
    final second = await server.peer;
    await second.acknowledge();
    listener.pause();
    await second.socket.close(1001);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.attempts, 2);
    expect(resumed, 1);
    listener.resume();
    final recovered = await server.peer;
    final id = await recovered.acknowledge();
    expect(resumed, 2);
    await listener.cancel();
    expect(await recovered.read(), {'type': 'complete', 'id': id});
    await recovered.expectClosed(1000);
  });

  test(
    'credential errors are terminal even when they resemble socket loss',
    () async {
      final server = await _Server.bind();
      var calls = 0;
      final client = server.client(
        upgradeHeaders: () async {
          calls++;
          throw const SocketException('secret');
        },
        resetRetriesAfter: const Duration(milliseconds: 1),
        reconnectDelays: const [Duration(milliseconds: 5)],
        repeatLastReconnectDelay: true,
      );
      await expectLater(
        client.subscribeRaw(_document),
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
      expect(calls, 1);
      expect(server.attempts, 0);
    },
  );

  test('cancel during header refresh suppresses later work', () async {
    final server = await _Server.bind();
    final headers = Completer<Map<String, String>>();
    final started = Completer<void>();
    var params = 0;
    final client = server.client(
      upgradeHeaders: () {
        if (params == 0) return const {};
        started.complete();
        return headers.future;
      },
      connectionParams: () => {'token': ++params},
      reconnectDelays: [Duration.zero],
    );
    final listener = client.subscribeRaw(_document).listen(null);
    final first = await server.peer;
    await first.read();
    await first.socket.close(1011);
    await started.future;
    await listener.cancel();
    headers.complete({'Authorization': 'late'});
    await Future<void>.delayed(Duration.zero);
    expect(params, 1);
    expect(server.attempts, 1);
  });

  test(
    'retries repeated transient handshakes and stops on HTTP rejection',
    () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      var attempts = 0;
      http.listen((request) {
        request.response.statusCode = ++attempts <= 3 ? 503 : 403;
        request.response.close();
      });
      final transport = WebSocketSubscriptionTransport(
        Uri.parse('ws://127.0.0.1:${http.port}'),
        reconnectDelays: const [Duration.zero, Duration(milliseconds: 1)],
        repeatLastReconnectDelay: true,
      );
      await expectLater(
        transport.subscribe(GraphQLRequest(_document)),
        emitsInOrder([
          emitsError(
            isA<GraphQLTransportException>().having(
              (e) => e.statusCode,
              'status',
              403,
            ),
          ),
          emitsDone,
        ]),
      );
      expect(attempts, 4);
    },
  );

  test('a failed WebSocket handshake reports one transport failure', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.close();
    });
    final transport = WebSocketSubscriptionTransport(
      Uri.parse('ws://127.0.0.1:${http.port}'),
    );
    await expectLater(
      transport.subscribe(GraphQLRequest(_document)),
      emitsInOrder([emitsError(isA<GraphQLTransportException>()), emitsDone]),
    );
  });
}

final class _Server {
  _Server(this.endpoint, this._peers);

  final Uri endpoint;
  final StreamIterator<_Peer> _peers;
  int attempts = 0;
  bool get connected => attempts > 0;

  Future<_Peer> get peer async {
    expect(await _peers.moveNext(), isTrue);
    return _peers.current;
  }

  static Future<_Server> bind({bool negotiate = true}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final peers = StreamController<_Peer>();
    final server = _Server(
      Uri.parse('ws://127.0.0.1:${http.port}/graphql'),
      StreamIterator(peers.stream),
    );
    addTearDown(server._peers.cancel);
    http.listen((request) async {
      server.attempts++;
      final authorization = request.headers.value('authorization');
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: negotiate
            ? (offered) {
                expect(offered, contains(_protocol));
                return _protocol;
              }
            : null,
      );
      addTearDown(socket.close);
      peers.add(_Peer(socket, authorization));
    });
    return server;
  }

  GraphQLClient client({
    FutureOr<Map<String, Object?>> Function()? connectionParams,
    FutureOr<Map<String, String>> Function()? upgradeHeaders,
    bool allowSingleError = false,
    List<Duration> reconnectDelays = const [],
    void Function(GraphQLRequest)? onResubscribe,
    bool repeatLastReconnectDelay = false,
    Duration? resetRetriesAfter,
    Duration? pingInterval,
    Duration ackTimeout = const Duration(seconds: 10),
  }) {
    final client = GraphQLClient.http(
      Uri.parse('https://example.test'),
      subscriptionTransport: WebSocketSubscriptionTransport(
        endpoint,
        connectionParams: connectionParams,
        upgradeHeaders: upgradeHeaders,
        allowSingleError: allowSingleError,
        reconnectDelays: reconnectDelays,
        onResubscribe: onResubscribe,
        repeatLastReconnectDelay: repeatLastReconnectDelay,
        resetRetriesAfter: resetRetriesAfter,
        pingInterval: pingInterval,
        ackTimeout: ackTimeout,
      ),
    );
    addTearDown(client.close);
    return client;
  }
}

final class _Peer {
  _Peer(this.socket, this.authorization)
    : messages = StreamIterator<Object?>(socket);

  final String? authorization;

  final WebSocket socket;
  final StreamIterator<Object?> messages;

  void send(Map<String, Object?> message) => socket.add(jsonEncode(message));

  Future<Map<String, Object?>> read() async {
    expect(await messages.moveNext(), isTrue);
    return jsonDecode(messages.current as String) as Map<String, Object?>;
  }

  Future<String> acknowledge() async {
    expect(await read(), {'type': 'connection_init'});
    send({'type': 'connection_ack'});
    final request = await read();
    expect(request['type'], 'subscribe');
    return request['id'] as String;
  }

  Future<void> expectClosed(int code) async {
    expect(await messages.moveNext(), isFalse);
    expect(socket.closeCode, code);
  }
}
