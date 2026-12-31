import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';

typedef _Outcome = MutationOutcome<EditBookData, GetBookData>;
const _query = GetBook(id: '42');
const _book =
    '{"id":"42","label":"A","revision":8,'
    '"subtitle":null,"status":"PUBLISHED","authors":[]}';
const _snapshot = '{"data":{"book":$_book}}';

Future<_Outcome> _submit(GraphQLClient client) => reconcileMutation(
  client,
  const EditBook(id: '42', patch: BookPatch()),
  query: _query,
  isRejected: (result) => result.statusCode == 400,
  confirms: (data) => data.editBook.id == '42',
  matches: (data) => data.book?.id == '42',
);

Stream<_Outcome> _recover(_Outcome outcome, GraphQLClient client) =>
    outcome.recoverAfterBackoff(
      client,
      query: _query,
      matches: (data) => data.book?.id == '42',
      fallbackBackoff: const Duration(milliseconds: 1),
    );

// Sign-out runs after decoding, before the queued result reaches its listener.
final class _CloseAfterDecode(final void Function() close)
    implements GraphQLQuery<GetBookData> {
  @override
  String get document => _query.document;

  @override
  String get operationName => _query.operationName;

  @override
  Map<String, Object?> get variables => _query.variables;

  @override
  GetBookData decode(Map<String, Object?> data) {
    scheduleMicrotask(close);
    return _query.decode(data);
  }
}

void main() {
  late List<String> operations;
  setUp(() => operations = []);

  GraphQLClient session(
    String account,
    FutureOr<http.Response> Function() write, {
    Future<http.Response> Function()? read,
    FutureOr<Map<String, String>> Function(GraphQLRequest)? headers,
  }) {
    final transport = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final name = body['operationName'];
      operations.add('$account/$name');
      if (name == 'EditBook') return write();
      if (read != null) return read();
      return http.Response(_snapshot, 200);
    });
    final client = GraphQLClient.http(
      Uri.https('books.example'),
      client: transport,
      requestHeaders: headers,
    );
    addTearDown(transport.close);
    addTearDown(client.close);
    return client;
  }

  for (final (status, body, state) in [
    (503, '', MutationState.uncertain),
    (429, '', MutationState.uncertain),
    (200, '{"data":{"editBook":$_book}}', MutationState.confirmed),
    (400, '{"errors":[{"message":"Invalid"}]}', MutationState.rejected),
  ]) {
    test(
      'retain late HTTP $status after sign-out without another read',
      () async {
        final sent = Completer<void>();
        final response = Completer<http.Response>();
        final client = session('A', () {
          sent.complete();
          return response.future;
        });
        final pending = _submit(client);
        await sent.future;
        client.close();
        response.complete(
          http.Response(
            body,
            status,
            headers: {
              if (body.isNotEmpty)
                'Content-Type': 'application/graphql-response+json',
            },
          ),
        );
        final outcome = await pending;
        expect(outcome.state, state);
        expect(outcome.write.statusCode, status);
        expect(outcome.write.stage, GraphQLRequestStage.response);
        expect(outcome.read, isNull);
        expect(outcome.canRecover, isFalse);
        expect(operations, ['A/EditBook']);
      },
    );
  }

  test('another session cannot take a deferred read for the same ID', () async {
    final first = session('A', () => http.Response('', 429));
    final next = session('B', () => http.Response('', 429));
    final outcome = await _submit(first);
    await expectLater(_recover(outcome, next).single, throwsStateError);
    expect(outcome.canRecover, isTrue);
    final checked = await _recover(outcome, first).single;
    expect(checked.state, MutationState.observed);
    expect(operations, ['A/EditBook', 'A/GetBook']);
  });

  test('closing before listen revokes the outstanding recovery', () async {
    final first = session('A', () => http.Response('', 429));
    final next = session('B', () => http.Response('', 429));
    final outcome = await _submit(first);
    final queued = _recover(outcome, first);
    first.close();
    expect(outcome.canRecover, isFalse);
    await expectLater(queued.single, throwsStateError);
    await expectLater(_recover(outcome, next).single, throwsStateError);
    expect(operations, ['A/EditBook']);
  });

  for (final status in [503, 429]) {
    test(
      'sign-out during delivery discards the read after HTTP $status',
      () async {
        final first = session('A', () => http.Response('', status));
        final query = _CloseAfterDecode(first.close);
        bool matches(GetBookData _) => fail('Matched after sign-out');
        final outcome = await reconcileMutation(
          first,
          const EditBook(id: '42', patch: BookPatch()),
          query: query,
          isRejected: (_) => false,
          confirms: (_) => false,
          matches: matches,
        );
        expect(outcome.state, MutationState.uncertain);
        expect(outcome.write.statusCode, status);
        expect(outcome.read, isNull);
        if (status == 429) {
          final delayed = outcome.recoverAfterBackoff(
            first,
            query: query,
            matches: matches,
            fallbackBackoff: const Duration(milliseconds: 1),
          );
          expect(await delayed.toList(), isEmpty);
        }
        expect(operations, ['A/EditBook', 'A/GetBook']);
      },
    );
  }

  test('closing discards an undelivered result while paused', () async {
    final replied = Completer<void>();
    final first = session(
      'A',
      () => http.Response('', 429),
      read: () async {
        replied.complete();
        return http.Response(_snapshot, 200);
      },
    );
    final outcome = await _submit(first);
    final done = Completer<void>();
    final subscription = outcome
        .recoverAfterBackoff(
          first,
          query: _query,
          matches: (_) => fail('Checked a result after sign-out'),
          fallbackBackoff: const Duration(milliseconds: 1),
        )
        .listen(
          (_) => fail('Delivered a result after sign-out'),
          onDone: done.complete,
        );
    subscription.pause();
    await replied.future;
    await Future<void>.delayed(Duration.zero);
    first.close();
    subscription.resume();
    await done.future;
    expect(operations, ['A/EditBook', 'A/GetBook']);
  });

  for (final waitingForHeaders in [true, false]) {
    test(
      'close during immediate query, waiting for headers $waitingForHeaders',
      () async {
        final started = Completer<GraphQLRequest>();
        final credentials = Completer<Map<String, String>>();
        final response = Completer<http.Response>();
        final client = session(
          'A',
          () => http.Response('', 503),
          headers: (request) {
            if (request.operationName == 'GetBook') {
              started.complete(request);
              if (waitingForHeaders) return credentials.future;
            }
            return const {};
          },
          read: () => response.future,
        );
        final pending = _submit(client);
        final query = await started.future;
        if (!waitingForHeaders) await Future<void>.delayed(Duration.zero);
        client.close();
        credentials.complete(const {});
        response.complete(http.Response(_snapshot, 200));
        final outcome = await pending;
        expect(query.isAborted, isTrue);
        expect(outcome.write.statusCode, 503);
        expect(outcome.state, MutationState.uncertain);
        expect(outcome.read, isNull);
        expect(outcome.canRecover, isFalse);
        expect(operations, ['A/EditBook', if (!waitingForHeaders) 'A/GetBook']);
      },
    );
  }

  test(
    'submitting on a client that was already closed is still an error',
    () async {
      final client = session('A', () => http.Response('', 429))..close();
      await expectLater(_submit(client), throwsStateError);
      expect(operations, isEmpty);
    },
  );
}
