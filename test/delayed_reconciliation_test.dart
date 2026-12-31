import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';

typedef _Outcome = MutationOutcome<EditBookData, GetBookData>;
const _book =
    '{"id":"42","revision":8,"label":"A",'
    '"subtitle":null,"status":"PUBLISHED","authors":[]}';
const _snapshot = '{"data":{"book":$_book}}';
const _graphql = {'content-type': 'application/graphql-response+json'};
const _fallback = Duration(milliseconds: 1);
const _query = GetBook(id: '42');

bool _matches(GetBookData data) =>
    data.book?.id == '42' && data.book?.status == Status.PUBLISHED;

final class _CancelDuringEncoding implements GraphQLQuery<GetBookData> {
  _CancelDuringEncoding(this.cancel);

  final void Function() cancel;

  @override
  String get document => _query.document;

  @override
  String get operationName => _query.operationName;

  @override
  Map<String, Object?> get variables {
    cancel();
    return _query.variables;
  }

  @override
  GetBookData decode(Map<String, Object?> data) => _query.decode(data);
}

void main() {
  late List<String> operations;
  late GraphQLClient client;

  Future<_Outcome> write({
    http.Response? response,
    FutureOr<http.Response> Function()? read,
    FutureOr<Map<String, String>> Function(GraphQLRequest)? headers,
    bool reject = false,
  }) async {
    operations = [];
    final transport = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final name = body['operationName'] as String;
      operations.add(name);
      if (name == 'EditBook') return response ?? http.Response('', 429);
      return read == null ? http.Response(_snapshot, 200) : read();
    });
    addTearDown(transport.close);
    client = GraphQLClient.http(
      Uri.https('books.example'),
      client: transport,
      requestHeaders: headers,
    );
    addTearDown(client.close);
    return reconcileMutation(
      client,
      const EditBook(id: '42', patch: BookPatch()),
      query: _query,
      isRejected: (_) => reject,
      confirms: (_) => true,
      matches: _matches,
    );
  }

  Stream<_Outcome> recover(
    _Outcome outcome, {
    Duration fallback = _fallback,
    Duration timeout = const Duration(seconds: 5),
    bool Function(GetBookData) matches = _matches,
  }) => outcome.recoverAfterBackoff(
    client,
    query: _query,
    matches: matches,
    fallbackBackoff: fallback,
    readTimeout: timeout,
  );

  test(
    'only listening starts the delay, followed by one bounded query',
    () async {
      const limit = Duration(milliseconds: 0x7fffffff);
      const long = Duration(seconds: 2147484);
      const timeout = Duration(seconds: 7);
      for (final (status, header, waits) in [
        (429, null, [_fallback]),
        (429, '0', [_fallback]),
        (429, 'invalid', [_fallback]),
        (429, '12', [const Duration(seconds: 12)]),
        (503, '2147484', [limit, long - limit]),
      ]) {
        final original = await write(
          response: http.Response(
            '',
            status,
            headers: {'retry-after': ?header},
          ),
        );
        final timers = <Duration>[];
        // Advance the wait without sleeping. Keep the actual read deadline.
        final outcome = await runZoned(
          () async {
            final stream = recover(original, timeout: timeout);
            await Future<void>.value();
            expect(original.canRecover, isTrue);
            expect(operations, ['EditBook']);
            expect(timers, isEmpty);
            final next = stream.single;
            expect(original.canRecover, isFalse);
            expect(operations, ['EditBook']);
            expect(timers, [waits.first]);
            return next;
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (_, parent, zone, delay, callback) {
              timers.add(delay);
              return parent.createTimer(
                zone,
                delay == timeout ? delay : Duration.zero,
                callback,
              );
            },
          ),
        );
        expect(timers, [...waits, timeout]);
        expect(outcome.state, MutationState.observed);
        expect(outcome.write, same(original.write));
        expect(outcome.write.statusCode, status);
        expect(original.read, isNull);
        expect(outcome.read!.result!.data!.book!.id, '42');
        expect(outcome.canRecover, isFalse);
        expect(operations, ['EditBook', 'GetBook']);
      }
    },
  );

  test('rejects invalid durations before claiming the skipped query', () async {
    final original = await write();
    for (final delay in [Duration.zero, -_fallback]) {
      expect(() => recover(original, fallback: delay), throwsArgumentError);
      expect(() => recover(original, timeout: delay), throwsArgumentError);
    }
    expect(original.canRecover, isTrue);
    expect(operations, ['EditBook']);
  });

  test('a second listener cannot schedule another read', () async {
    final original = await write();
    final stream = recover(original);
    final second = recover(original);
    final next = stream.single;
    expect(() => stream.listen(null), throwsStateError);
    await expectLater(second.single, throwsStateError);
    expect((await next).state, MutationState.observed);
    await expectLater(recover(original).single, throwsStateError);
    expect(operations, ['EditBook', 'GetBook']);
  });

  test('resolved writes and attempted reads are ineligible', () async {
    for (final state in [
      MutationState.notSent,
      MutationState.rejected,
      MutationState.confirmed,
      MutationState.observed,
      MutationState.uncertain,
    ]) {
      final original = await write(
        response: switch (state) {
          MutationState.confirmed => http.Response(
            '{"data":{"editBook":$_book}}',
            200,
          ),
          MutationState.rejected => http.Response(
            '{"errors":[{"message":"Invalid"}]}',
            429,
            headers: _graphql,
          ),
          _ => http.Response('', 503),
        },
        reject: state == MutationState.rejected,
        headers: state == MutationState.notSent
            ? (_) => throw StateError('Signed out')
            : null,
        read: state == MutationState.uncertain
            ? () => http.Response('', 429)
            : null,
      );
      expect(original.state, state);
      expect(original.canRecover, isFalse);
      await expectLater(recover(original).single, throwsStateError);
      expect(operations, [
        if (state != MutationState.notSent) 'EditBook',
        if (original.read != null) 'GetBook',
      ]);
    }
  });

  test(
    'partial, stale, malformed and throttled reads remain uncertain',
    () async {
      for (final response in [
        http.Response(
          '{"data":{"book":$_book},"errors":[{"message":"Incomplete"}]}',
          200,
        ),
        http.Response(_snapshot.replaceAll('42', '99'), 200),
        http.Response('{', 200),
        http.Response(_snapshot, 503, headers: _graphql),
        http.Response('', 429, headers: {'retry-after': '30'}),
      ]) {
        final original = await write(
          response: http.Response(
            '{"errors":[{"message":"Slow down"}]}',
            429,
            headers: _graphql,
          ),
          read: () => response,
        );
        final outcome = await recover(original).single;
        expect(outcome.state, MutationState.uncertain);
        expect(outcome.write, same(original.write));
        expect(outcome.write.result!.errors.single.message, 'Slow down');
        final read = outcome.read!;
        expect(read.statusCode, response.statusCode);
        if (response.statusCode == 429) {
          expect(read.retryAfter, const Duration(seconds: 30));
          expect(read.exception, isA<GraphQLTransportException>());
        } else if (response.body == '{') {
          expect(read.exception, isA<GraphQLProtocolException>());
        }
        expect(outcome.canRecover, isFalse);
        expect(operations, ['EditBook', 'GetBook']);
      }
    },
  );

  test(
    'predicate exceptions propagate even for transport error types',
    () async {
      final original = await write();
      const failure = GraphQLTransportException('Predicate failed');
      await expectLater(
        recover(original, matches: (_) => throw failure).single,
        throwsA(same(failure)),
      );
      expect(operations, ['EditBook', 'GetBook']);
    },
  );

  test(
    'read timeout preserves the write and a separate failed attempt',
    () async {
      final late = Completer<http.Response>();
      final original = await write(read: () => late.future);
      final outcome = await recover(original, timeout: _fallback).single;
      expect(outcome.state, MutationState.uncertain);
      expect(outcome.write, same(original.write));
      expect(
        (outcome.read!.exception as GraphQLTransportException).cause,
        isA<TimeoutException>(),
      );
      late.complete(http.Response(_snapshot, 200));
      expect(operations, ['EditBook', 'GetBook']);
    },
  );

  test('immediate cancellation releases the wait without sending', () async {
    final original = await write();
    const delay = Duration(minutes: 2);
    late Timer timer;
    final subscription = runZoned(
      () => recover(original, fallback: delay).listen((_) => fail('Canceled')),
      zoneSpecification: ZoneSpecification(
        createTimer: (_, parent, zone, duration, callback) {
          expect(duration, delay);
          return timer = parent.createTimer(zone, duration, callback);
        },
      ),
    );
    expect(timer.isActive, isTrue);
    await subscription.cancel();
    expect(timer.isActive, isFalse);
    await expectLater(recover(original).single, throwsStateError);
    expect(operations, ['EditBook']);
  });

  test('closing the client cancels the wait and ends recovery', () async {
    final original = await write();
    const delay = Duration(minutes: 2);
    late Timer timer;
    final outcomes = runZoned(
      () => recover(original, fallback: delay).toList(),
      zoneSpecification: ZoneSpecification(
        createTimer: (_, parent, zone, duration, callback) {
          expect(duration, delay);
          return timer = parent.createTimer(zone, duration, callback);
        },
      ),
    );
    expect(timer.isActive, isTrue);
    client.close();
    await Future<void>.delayed(Duration.zero);
    expect(timer.isActive, isFalse);
    expect(await outcomes, isEmpty);
    expect(operations, ['EditBook']);
  });

  test(
    'cancellation during variable encoding prevents the query POST',
    () async {
      final original = await write();
      final canceled = Completer<void>();
      late StreamSubscription<_Outcome> subscription;
      final query = _CancelDuringEncoding(() {
        canceled.complete(subscription.cancel());
      });
      subscription = original
          .recoverAfterBackoff(
            client,
            query: query,
            matches: _matches,
            fallbackBackoff: _fallback,
          )
          .listen((_) => fail('Canceled'));
      await canceled.future;
      await Future<void>.delayed(Duration.zero);
      expect(operations, ['EditBook']);
    },
  );

  test('sign-out during credential lookup prevents the query POST', () async {
    final lookup = Completer<GraphQLRequest>();
    final credentials = Completer<Map<String, String>>();
    final original = await write(
      headers: (request) {
        if (request.operationName == 'EditBook') return const {};
        lookup.complete(request);
        return credentials.future;
      },
    );
    final subscription = recover(original).listen((_) => fail('Canceled'));
    final request = await lookup.future;
    await subscription.cancel();
    expect(request.isAborted, isTrue);
    credentials.complete(const {});
    await Future<void>.delayed(Duration.zero);
    expect(operations, ['EditBook']);
  });

  test(
    'canceling an active read drops late replies and releases its timeout',
    () async {
      for (final succeeds in [true, false]) {
        final started = Completer<void>();
        final late = Completer<http.Response>();
        final original = await write(
          read: () {
            started.complete();
            return late.future;
          },
        );
        const timeout = Duration(minutes: 2);
        late Timer deadline;
        final subscription = runZoned(
          () =>
              recover(
                original,
                timeout: timeout,
                matches: (_) => fail('Canceled'),
              ).listen(
                (_) => fail('Canceled'),
                onError: (Object _) => fail('Canceled'),
              ),
          zoneSpecification: ZoneSpecification(
            createTimer: (_, parent, zone, delay, callback) {
              final timer = parent.createTimer(zone, delay, callback);
              if (delay == timeout) deadline = timer;
              return timer;
            },
          ),
        );
        await started.future;
        expect(deadline.isActive, isTrue);
        await subscription.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(deadline.isActive, isFalse);
        if (succeeds) {
          late.complete(http.Response(_snapshot, 200));
        } else {
          late.completeError(http.ClientException('Offline'));
        }
        await Future<void>.delayed(Duration.zero);
        expect(operations, ['EditBook', 'GetBook']);
      }
    },
  );
}
