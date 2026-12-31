@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/io_client.dart';
import 'package:test/test.dart';

import '../example/readings.dart' show Json, Readings;
import '../example/readings.g.dart';
import '../example/recovery.dart' show signOut, watchRide;

Json _sample(int time, int value) => {'elapsedMs': time, 'value': value};

Json _payload(Json readings) => {
  'data': {
    'readings': {'speed': null, 'cadence': null, ...readings},
  },
};

typedef _Peer = ({WebSocket socket, StreamIterator<Object?> frames, String id});

void main() {
  const ride = 'ride-1';
  late Uri endpoint;
  late IOClient http;
  late StreamIterator<WebSocket> peers;
  late StreamIterator<HttpRequest> posts;
  late int upgrades;
  late int reads;

  setUp(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    endpoint = Uri.http('127.0.0.1:${server.port}', '/graphql');
    http = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
    addTearDown(http.close);
    final sockets = StreamController<WebSocket>();
    final requests = StreamController<HttpRequest>();
    peers = StreamIterator(sockets.stream);
    posts = StreamIterator(requests.stream);
    addTearDown(peers.cancel);
    addTearDown(posts.cancel);
    upgrades = reads = 0;
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        upgrades++;
        final socket = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (_) => 'graphql-transport-ws',
        );
        addTearDown(socket.close);
        sockets.add(socket);
      } else {
        reads++;
        requests.add(request);
      }
    });
  });

  GraphQLClient session([String? account]) {
    final client = GraphQLClient.http(
      endpoint,
      client: http,
      headers: {'x-account': ?account},
      subscriptionTransport: WebSocketSubscriptionTransport(
        endpoint.replace(scheme: 'ws'),
        connectionParams: account == null ? null : () => {'account': account},
        reconnectDelays: const [Duration.zero],
      ),
    );
    addTearDown(client.close);
    return client;
  }

  Future<HttpResponse> snapshot([String? account]) async {
    expect(await posts.moveNext(), isTrue);
    final request = posts.current;
    expect(request.method, 'POST');
    expect(request.headers.value('x-account'), account);
    expect(jsonDecode(await utf8.decoder.bind(request).join()), {
      'operationName': 'GetReadings',
      'variables': {'rideId': ride},
      'query': const GetReadings(rideId: ride).document,
    });
    request.response.headers.contentType = ContentType.json;
    return request.response;
  }

  Future<void> reply(HttpResponse response, Json fields) async {
    response.write(jsonEncode(_payload(fields)));
    await response.close();
  }

  Future<_Peer> connect([String? account]) async {
    expect(await peers.moveNext(), isTrue);
    final socket = peers.current;
    final frames = StreamIterator<Object?>(socket);
    expect(await frames.moveNext(), isTrue);
    expect(jsonDecode(frames.current as String), {
      'type': 'connection_init',
      if (account != null) 'payload': {'account': account},
    });
    socket.add(jsonEncode({'type': 'connection_ack'}));
    expect(await frames.moveNext(), isTrue);
    final message = jsonDecode(frames.current as String) as Json;
    expect(message['type'], 'subscribe');
    expect(message['payload'], {
      'operationName': 'WatchReadings',
      'variables': {'rideId': ride},
      'query': const WatchReadings(rideId: ride).document,
    });
    return (socket: socket, frames: frames, id: message['id'] as String);
  }

  void send(_Peer peer, Json fields) => peer.socket.add(
    jsonEncode({'type': 'next', 'id': peer.id, 'payload': _payload(fields)}),
  );

  Future<void> expectComplete(_Peer peer) async {
    expect(await peer.frames.moveNext(), isTrue);
    expect(jsonDecode(peer.frames.current as String), {
      'type': 'complete',
      'id': peer.id,
    });
    expect(await peer.frames.moveNext(), isFalse);
  }

  test(
    'a quiet reconnect recovers each field and cancellation sends complete',
    () async {
      final client = session();
      final states = StreamIterator(watchRide(client, ride).take(4));
      addTearDown(states.cancel);
      Future<Readings> nextState() async {
        expect(await states.moveNext(), isTrue);
        return states.current;
      }

      final initial = nextState();
      final first = await connect();
      await reply(await snapshot(), {
        'speed': _sample(1000, 20),
        'cadence': _sample(1000, 75),
      });
      final baseline = await initial;
      expect((baseline.speed?.value, baseline.cadence?.value), (20, 75));
      expect(reads, 1);

      // Keep the listener active through a disconnect before the first event.
      final live = nextState();
      final closed = first.frames.moveNext();
      await first.socket.close(WebSocketStatus.goingAway);
      expect(await closed, isFalse);
      final second = await connect();
      // Require a recovery POST before the server sends any live data.
      final response = await snapshot();
      send(second, {'speed': _sample(5000, 24)});
      final event = await live;
      expect((event.speed?.value, event.cadence?.value), (24, 75));

      final merged = nextState();
      await reply(response, {
        'speed': _sample(3000, 21),
        'cadence': _sample(4000, 80),
      });
      final recovered = await merged;
      expect((recovered.speed?.value, recovered.cadence?.value), (24, 80));
      expect(
        (recovered.speed?.elapsedMs, recovered.cadence?.elapsedMs),
        (5000, 4000),
      );

      final last = nextState();
      send(second, {'speed': _sample(5000, 30), 'cadence': _sample(4000, 90)});
      send(second, {'speed': null, 'cadence': _sample(6000, 82)});
      send(second, {'speed': _sample(7000, 28)});
      final finalState = await last;
      expect((finalState.speed?.value, finalState.cadence?.value), (24, 82));
      expect(await states.moveNext(), isFalse);
      await expectComplete(second);
      expect((upgrades, reads), (2, 2));
    },
  );

  test('sign-out isolates buffered events and late snapshots', () async {
    final values = <Readings>[];
    final errors = <Object>[];
    final first = session('a');
    final listener = watchRide(
      first,
      ride,
    ).listen(values.add, onError: errors.add);
    addTearDown(listener.cancel);
    final old = await connect('a');
    final pending = await snapshot('a');
    listener.pause();
    send(old, {'speed': _sample(9000, 99)});
    // The pong proves the socket processed the preceding frame during pause.
    old.socket.add(jsonEncode({'type': 'ping'}));
    expect(await old.frames.moveNext(), isTrue);
    expect(jsonDecode(old.frames.current as String), {'type': 'pong'});
    await signOut(first, listener);
    await expectComplete(old);

    final second = session('b');
    final ready = Completer<void>();
    final other = watchRide(second, ride).listen((state) {
      values.add(state);
      if (state.cadence != null) ready.complete();
    }, onError: errors.add);
    addTearDown(other.cancel);
    final current = await connect('b');
    final fresh = await snapshot('b');
    await reply(pending, {'speed': _sample(10000, 100)});
    await reply(fresh, {'cadence': _sample(1000, 70)});
    await ready.future;
    await signOut(second, other);
    await expectComplete(current);
    expect(values.single.speed, isNull);
    expect(values.single.cadence!.value, 70);
    expect(errors, isEmpty);
    expect((upgrades, reads), (2, 2));
  });
}
