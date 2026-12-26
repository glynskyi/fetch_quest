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
import '../example/recovery.dart' show watchRide;

Json _sample(int time, int value) => {'elapsedMs': time, 'value': value};

Json _payload(Json readings) => {
  'data': {'readings': readings},
};

void main() {
  test(
    'a quiet reconnect recovers each field and cancellation sends complete',
    () async {
      const ride = 'ride-1';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sockets = StreamController<WebSocket>();
      final peers = StreamIterator(sockets.stream);
      addTearDown(peers.cancel);
      final recovery = Completer<HttpResponse>();
      var upgrades = 0;
      var reads = 0;
      server.listen((request) async {
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          upgrades++;
          final socket = await WebSocketTransformer.upgrade(
            request,
            protocolSelector: (_) => 'graphql-transport-ws',
          );
          addTearDown(socket.close);
          sockets.add(socket);
          return;
        }
        expect(request.method, 'POST');
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'operationName': 'GetReadings',
          'variables': {'rideId': ride},
          'query': const GetReadings(rideId: ride).document,
        });
        request.response.headers.contentType = ContentType.json;
        if (++reads == 1) {
          request.response.write(
            jsonEncode(
              _payload({
                'speed': _sample(1000, 20),
                'cadence': _sample(1000, 75),
              }),
            ),
          );
          await request.response.close();
        } else {
          recovery.complete(request.response);
        }
      });

      final endpoint = Uri.http('127.0.0.1:${server.port}', '/graphql');
      final http = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
      addTearDown(http.close);
      final client = GraphQLClient.http(
        endpoint,
        client: http,
        subscriptionTransport: WebSocketSubscriptionTransport(
          endpoint.replace(scheme: 'ws'),
          reconnectDelays: const [Duration.zero],
        ),
      );
      addTearDown(client.close);
      final states = StreamIterator(watchRide(client, ride).take(4));
      addTearDown(states.cancel);
      Future<Readings> nextState() async {
        expect(await states.moveNext(), isTrue);
        return states.current;
      }

      Future<({WebSocket socket, StreamIterator<Object?> frames, String id})>
      connect() async {
        expect(await peers.moveNext(), isTrue);
        final socket = peers.current;
        final frames = StreamIterator<Object?>(socket);
        expect(await frames.moveNext(), isTrue);
        expect(jsonDecode(frames.current as String), {
          'type': 'connection_init',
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

      final initial = nextState();
      final first = await connect();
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
      final response = await recovery.future;
      void send(Json fields) => second.socket.add(
        jsonEncode({
          'type': 'next',
          'id': second.id,
          'payload': _payload(fields),
        }),
      );
      send({'speed': _sample(5000, 24)});
      final event = await live;
      expect((event.speed?.value, event.cadence?.value), (24, 75));

      final merged = nextState();
      response.write(
        jsonEncode(
          _payload({'speed': _sample(3000, 21), 'cadence': _sample(4000, 80)}),
        ),
      );
      await response.close();
      final recovered = await merged;
      expect((recovered.speed?.value, recovered.cadence?.value), (24, 80));
      expect(
        (recovered.speed?.elapsedMs, recovered.cadence?.elapsedMs),
        (5000, 4000),
      );

      final last = nextState();
      send({'speed': _sample(5000, 30), 'cadence': _sample(4000, 90)});
      send({'speed': null, 'cadence': _sample(6000, 82)});
      send({'speed': _sample(7000, 28)});
      final finalState = await last;
      expect((finalState.speed?.value, finalState.cadence?.value), (24, 82));
      expect(await states.moveNext(), isFalse);
      expect(await second.frames.moveNext(), isTrue);
      expect(jsonDecode(second.frames.current as String), {
        'type': 'complete',
        'id': second.id,
      });
      expect(await second.frames.moveNext(), isFalse);
      expect((upgrades, reads), (2, 2));
    },
  );
}
