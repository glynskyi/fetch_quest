import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';

typedef _Json = Map<String, Object?>;

const _book = GetBook(id: '42');

_Json _data(String title) => {
  'data': {
    'book': {
      'id': '42',
      'revision': null,
      'label': title,
      'subtitle': null,
      'status': 'DRAFT',
      'authors': <Object?>[],
    },
  },
};

final class _Server implements GraphQLTransport {
  final requests = <GraphQLRequest>[];
  final replies = <Completer<_Json>>[];

  @override
  Future<_Json> send(GraphQLRequest request) {
    requests.add(request);
    final reply = Completer<_Json>();
    replies.add(reply);
    return reply.future;
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late _Server server;
  late GraphQLClient client;
  late StreamController<void> events;

  setUp(() {
    server = _Server();
    client = GraphQLClient(server);
    events = StreamController<void>(sync: true);
    addTearDown(client.close);
  });

  Stream<GraphQLResult<GetBookData>> watch() =>
      client.watchQuery(_book, refreshOn: events.stream);

  test('lazy watch runs even when the signal stream is empty', () async {
    final stream = watch();
    expect(server.requests, isEmpty);
    expect(events.hasListener, isFalse);
    final first = stream.single;
    expect(events.hasListener, isTrue);
    expect(server.requests.single.toJson(), {
      'operationName': 'GetBook',
      'query': _book.document,
      'variables': {'id': '42'},
    });
    await events.close();
    expect(server.requests.single.isAborted, isFalse);
    server.replies.single.complete(_data('First'));
    expect((await first).dataOrThrow.book!.label, 'First');
    expect(server.requests.single.isAborted, isFalse);
  });

  test('coalesces overlapping signals and drains the final read', () async {
    final values = watch().map((r) => r.dataOrThrow.book!.label).toList();
    for (var i = 0; i < 1000; i++) {
      events.add(null);
    }
    expect(server.requests, hasLength(1));
    server.replies.single.complete(_data('A'));
    await _flush();
    expect(server.requests, hasLength(2));
    events
      ..add(null)
      ..add(null);
    await events.close();
    server.replies[1].complete(_data('B'));
    await _flush();
    expect(server.requests, hasLength(3));
    server.replies.last.complete(_data('C'));
    expect(await values, ['A', 'B', 'C']);
  });

  test('pause retains one invalidation until resumed', () async {
    final labels = <String>[];
    final listener = watch().listen(
      (r) => labels.add(r.dataOrThrow.book!.label),
    );
    listener.pause();
    server.replies.single.complete(_data('Before'));
    await _flush();
    events
      ..add(null)
      ..add(null);
    await events.close();
    expect(labels, isEmpty);
    expect(server.requests, hasLength(1));
    listener.resume();
    await _flush();
    expect(labels, ['Before']);
    expect(server.requests, hasLength(2));
    server.replies.last.complete(_data('After'));
    await listener.asFuture<void>();
    expect(labels, ['Before', 'After']);
  });

  test('first cancels a queued refresh before it starts', () async {
    final first = watch().first;
    events.add(null);
    server.replies.single.complete(_data('Only'));
    await first;
    await _flush();
    expect(server.requests, hasLength(1));
    expect(events.hasListener, isFalse);
  });

  test('asynchronous signal behind a queued result respects first', () async {
    final signals = StreamController<void>();
    final first = client.watchQuery(_book, refreshOn: signals.stream).first;
    server.replies.single.complete(_data('Only'));
    signals.add(null);
    await first;
    await signals.close();
    expect(server.requests, hasLength(1));
  });

  test(
    'cancelOnError stops a synchronous signal after a source error',
    () async {
      final failure = StateError('unavailable');
      final listener = watch().listen(
        (_) {},
        onError: (Object error) => expect(error, same(failure)),
        cancelOnError: true,
      );
      server.replies.single.complete(_data('First'));
      await _flush();
      events
        ..addError(failure)
        ..add(null);
      await events.close();
      await listener.cancel();
      expect(server.requests, hasLength(1));
    },
  );

  test('query and source errors allow recovery and partial data', () async {
    final failure = StateError('signal source failed');
    final result = expectLater(
      watch(),
      emitsInOrder([
        emitsError(same(failure)),
        emitsError(isA<GraphQLTransportException>()),
        emitsError(isA<GraphQLProtocolException>()),
        isA<GraphQLResult<GetBookData>>()
            .having((r) => r.data?.book?.label, 'title', 'Available')
            .having((r) => r.errors.single.message, 'error', 'Hidden'),
        emitsDone,
      ]),
    );
    events
      ..addError(failure)
      ..add(null);
    server.replies.single.completeError(StateError('offline'));
    await _flush();
    events.add(null);
    server.replies[1].complete({
      'data': {'book': 1},
    });
    await _flush();
    await events.close();
    server.replies[2].complete({
      ..._data('Available'),
      'errors': [
        {'message': 'Hidden'},
      ],
    });
    await result;
  });

  test('timeout aborts one read and the next signal can recover', () async {
    final results = client.watchQuery(
      _book,
      refreshOn: events.stream,
      timeout: const Duration(milliseconds: 50),
    );
    final seen = expectLater(
      results,
      emitsInOrder([
        emitsError(
          isA<GraphQLTransportException>().having(
            (e) => e.timeoutPhase,
            'phase',
            GraphQLTimeoutPhase.transport,
          ),
        ),
        isA<GraphQLResult<GetBookData>>().having(
          (r) => r.dataOrThrow.book!.label,
          'title',
          'Second',
        ),
        emitsDone,
      ]),
    );
    await server.requests.single.abortTrigger;
    await _flush();
    events.add(null);
    await events.close();
    server.replies.last.complete(_data('Second'));
    server.replies.first.complete(_data('Late'));
    await seen;
    expect(server.requests.first.isAborted, isTrue);
    expect(server.requests.last.isAborted, isFalse);
  });

  test('cancel while paused aborts pending work and awaits cleanup', () async {
    final cleanup = Completer<void>();
    events.onCancel = () => cleanup.future;
    final listener = watch().listen((_) => fail('late event'));
    final request = server.requests.single;
    listener.pause();
    events.add(null);
    var canceled = false;
    final cancel = listener.cancel().then((_) => canceled = true);
    await request.abortTrigger;
    expect(events.hasListener, isFalse);
    expect(canceled, isFalse);
    server.replies.single.completeError(StateError('late failure'));
    cleanup.complete();
    await cancel;
    expect(server.requests, hasLength(1));
  });

  test('client close detaches signals and discards late responses', () async {
    final results = watch().toList();
    final pending = server.requests.single;
    events.add(null);
    client.close();
    expect(pending.isAborted, isTrue);
    expect(events.hasListener, isFalse);
    server.replies.single.complete(_data('Late'));
    expect(await results, isEmpty);
    await expectLater(
      watch(),
      emitsInOrder([emitsError(isStateError), emitsDone]),
    );
    expect(server.requests, hasLength(1));
  });

  test(
    'closing one signal source cannot fail a sibling during close',
    () async {
      final other = StreamController<void>(sync: true);
      events.onCancel = () => other.addError(StateError('late signal'));
      final a = watch().toList();
      final b = client.watchQuery(_book, refreshOn: other.stream).toList();
      client.close();
      expect(await a, isEmpty);
      expect(await b, isEmpty);
      expect(server.requests.every((request) => request.isAborted), isTrue);
    },
  );

  test('handles client close during signal setup and failed listen', () async {
    events.onListen = client.close;
    expect(await watch().toList(), isEmpty);
    expect(events.hasListener, isFalse);
    final other = GraphQLClient(server);
    addTearDown(other.close);
    await expectLater(
      other.watchQuery(_book, refreshOn: events.stream),
      emitsInOrder([emitsError(isStateError), emitsDone]),
    );
    expect(server.requests, isEmpty);
  });

  test('two listeners on one signal source cancel independently', () async {
    final signals = StreamController<String>.broadcast(sync: true);
    final a = client.watchQuery(_book, refreshOn: signals.stream).listen(null);
    final b = client.watchQuery(_book, refreshOn: signals.stream).toList();
    await a.cancel();
    expect(server.requests.first.isAborted, isTrue);
    expect(server.requests.last.isAborted, isFalse);
    signals.add('changed');
    await signals.close();
    server.replies[1].complete(_data('One'));
    await _flush();
    server.replies[2].complete(_data('Two'));
    expect((await b).map((r) => r.data?.book?.label), ['One', 'Two']);
    expect(server.requests, hasLength(3));
  });

  test('per-read auth and HTTP status survive refreshes', () async {
    var count = 0;
    final headers = <String?>[];
    final mock = MockClient((request) async {
      headers.add(request.headers['authorization']);
      return http.Response('{"data":{"book":null}}', 200);
    });
    addTearDown(mock.close);
    final httpClient = GraphQLClient.http(
      Uri.https('example.org', '/graphql'),
      client: mock,
      requestHeaders: (_) => {'authorization': 'session-${++count}'},
    );
    addTearDown(httpClient.close);
    final results = httpClient
        .watchQuery(_book, refreshOn: events.stream)
        .toList();
    events.add(null);
    await events.close();
    expect((await results).map((r) => r.statusCode), [200, 200]);
    expect(headers, ['session-1', 'session-2']);
  });

  test('cancel during header lookup prevents the HTTP request', () async {
    var sent = false;
    final mock = MockClient((request) async {
      sent = true;
      return http.Response('{"data":null}', 200);
    });
    addTearDown(mock.close);
    final headers = Completer<Map<String, String>>();
    final httpClient = GraphQLClient.http(
      Uri.https('example.org', '/graphql'),
      client: mock,
      requestHeaders: (_) => headers.future,
    );
    addTearDown(httpClient.close);
    final listener = httpClient
        .watchQuery(_book, refreshOn: events.stream)
        .listen(null);
    await listener.cancel();
    headers.complete({});
    await _flush();
    expect(sent, isFalse);
  });

  test('rejects invalid timeouts before listening', () {
    expect(
      () => client.watchQuery(
        _book,
        refreshOn: events.stream,
        timeout: Duration.zero,
      ),
      throwsArgumentError,
    );
    expect(events.hasListener, isFalse);
  });
}
