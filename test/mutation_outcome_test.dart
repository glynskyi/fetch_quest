import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/books.g.dart';
import '../example/mutation_outcome.dart'
    show NextStep, Outcome, SessionExpired, publishBook;

const _published =
    '{"id":"42","revision":8,"label":"A",'
    '"subtitle":null,"status":"PUBLISHED","authors":[]}';
const _edit = '{"data":{"editBook":$_published}}';
const _snapshot = '{"data":{"book":$_published}}';
const _partial = '"errors":[{"message":"Incomplete"}]';
const _graphql = {'content-type': 'application/graphql-response+json'};
const _short = Duration(milliseconds: 25);
const _long = Duration(seconds: 5);

typedef _Reply = FutureOr<http.Response> Function();

Future<Outcome> _attempt(
  _Reply edit, {
  _Reply? read,
  Object? headerError,
  Duration requestTimeout = _long,
  Duration? writeTimeout,
  Duration readTimeout = _long,
}) async {
  final sends = <Map<String, Object?>>[];
  final httpClient = MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    sends.add(body);
    return body['operationName'] == 'EditBook' ? edit() : read!();
  });
  addTearDown(httpClient.close);
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
    requestTimeout: requestTimeout,
    requestHeaders: (_) {
      if (headerError != null) throw headerError;
      return const {};
    },
  );
  addTearDown(client.close);

  try {
    return await publishBook(
      client,
      previousRevision: 7,
      writeTimeout: writeTimeout,
      readTimeout: readTimeout,
    );
  } finally {
    // Assert outside the mock so a failed assertion cannot be caught as a
    // transport failure by the reconciliation logic.
    expect(sends.map((body) => body['operationName']), [
      if (headerError == null &&
          readTimeout > Duration.zero &&
          (writeTimeout ?? requestTimeout) > Duration.zero)
        'EditBook',
      if (read != null) 'GetBook',
    ]);
    for (final body in sends) {
      expect(body['variables'], {
        'id': '42',
        if (body['operationName'] == 'EditBook')
          'patch': {'status': 'PUBLISHED'},
      });
    }
  }
}

void main() {
  test('a 429 skips the query with or without a usable Retry-After', () async {
    for (final headers in [
      <String, String>{},
      {'retry-after': 'invalid'},
      {'retry-after': '0'},
      {'retry-after': '30'},
      _graphql,
    ]) {
      expect(
        await _attempt(
          () => http.Response('{$_partial}', 429, headers: headers),
        ),
        (
          stage: GraphQLRequestStage.response,
          status: 429,
          retryAfter: switch (headers['retry-after']) {
            '30' => const Duration(seconds: 30),
            '0' => Duration.zero,
            _ => null,
          },
          next: NextStep.waitBeforeReading,
        ),
      );
    }
  });

  test('an ambiguous write retains the delay and schedules no read', () async {
    final sent = <Object?>[];
    final httpClient = MockClient((request) async {
      sent.add(
        (jsonDecode(request.body) as Map<String, Object?>)['operationName'],
      );
      return http.Response('', 503, headers: {'retry-after': '60'});
    });
    addTearDown(httpClient.close);
    final client = GraphQLClient.http(
      Uri.https('books.example'),
      client: httpClient,
    );
    addTearDown(client.close);
    final outcome = await reconcileMutation(
      client,
      const EditBook(id: '42', patch: BookPatch()),
      query: const GetBook(id: '42'),
      isRejected: (_) => fail('no typed response'),
      confirms: (_) => fail('no typed response'),
      matches: (_) => fail('read skipped'),
    );
    expect(outcome.state, MutationState.uncertain);
    expect(outcome.write.retryAfter, const Duration(minutes: 1));
    expect(outcome.write.stage, GraphQLRequestStage.response);
    expect(outcome.write.statusCode, 503);
    expect(outcome.read, isNull);
    expect(sent, ['EditBook']);
  });

  test('a GraphQL error or unreadable 503 can defer recovery', () async {
    for (final body in ['{$_partial}', '{', '{"data":{"editBook":{}}}']) {
      final outcome = await _attempt(
        () => http.Response(
          body,
          503,
          headers: {..._graphql, 'retry-after': '32'},
        ),
      );
      expect(outcome, (
        stage: GraphQLRequestStage.response,
        status: 503,
        retryAfter: const Duration(seconds: 32),
        next: NextStep.waitBeforeReading,
      ));
    }
  });

  test('a throttled recovery query exposes its own delay', () async {
    final outcome = await _attempt(
      () => throw http.ClientException('Lost reply'),
      read: () => http.Response('', 429, headers: {'retry-after': '12'}),
    );
    expect(outcome, (
      stage: GraphQLRequestStage.inFlight,
      status: null,
      retryAfter: const Duration(seconds: 12),
      next: NextStep.keepPending,
    ));
  });

  test(
    'a non-429 with zero or invalid delay permits one recovery read',
    () async {
      for (final value in ['0', 'invalid']) {
        final outcome = await _attempt(
          () => http.Response('', 503, headers: {'retry-after': value}),
          read: () => http.Response(_snapshot, 200),
        );
        expect(outcome.next, NextStep.showObservedState);
      }
    },
  );

  test('a validation rejection needs no recovery query', () async {
    const body =
        '{"errors":[{"message":"Invalid edit",'
        '"extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}';
    expect(await _attempt(() => http.Response(body, 400, headers: _graphql)), (
      stage: GraphQLRequestStage.response,
      status: 400,
      retryAfter: null,
      next: NextStep.fixRequest,
    ));
  });

  test('a write override expires independently of the read deadline', () async {
    final outcome = await _attempt(
      () => Completer<http.Response>().future,
      writeTimeout: _short,
      read: () async {
        await Future<void>.delayed(_short * 2);
        return http.Response(_snapshot, 200);
      },
    ).timeout(const Duration(seconds: 3));
    expect(outcome.next, NextStep.showObservedState);
  });

  test(
    'a failed query retains both exceptions and their HTTP statuses',
    () async {
      final httpClient = MockClient(
        (request) async => request.body.contains('EditBook')
            ? http.Response('{"data":{"editBook":{}},$_partial}', 200)
            : http.Response('', 502),
      );
      addTearDown(httpClient.close);
      final client = GraphQLClient.http(
        Uri.https('books.example'),
        client: httpClient,
      );
      addTearDown(client.close);
      final outcome = await reconcileMutation(
        client,
        const EditBook(id: '42', patch: BookPatch()),
        query: const GetBook(id: '42'),
        isRejected: (_) => fail('no typed response'),
        confirms: (_) => fail('write failed'),
        matches: (_) => fail('read failed'),
      );
      expect(outcome.state, MutationState.uncertain);
      expect(outcome.write.statusCode, 200);
      final error = outcome.write.exception as GraphQLProtocolException;
      expect(error.rawResult!.errors.single.message, 'Incomplete');
      expect(outcome.read!.exception, isA<GraphQLTransportException>());
      expect(outcome.read!.statusCode, 502);
    },
  );

  test(
    'partial write data and the observed snapshot remain available',
    () async {
      final httpClient = MockClient(
        (request) async => http.Response(
          request.body.contains('EditBook')
              ? '{"data":{"editBook":$_published},$_partial}'
              : _snapshot,
          200,
        ),
      );
      addTearDown(httpClient.close);
      final client = GraphQLClient.http(
        Uri.https('books.example'),
        client: httpClient,
      );
      addTearDown(client.close);
      final outcome = await reconcileMutation(
        client,
        const EditBook(id: '42', patch: BookPatch()),
        query: const GetBook(id: '42'),
        isRejected: (_) => false,
        confirms: (_) => fail('partial data cannot confirm a write'),
        matches: (data) => data.book?.id == '42',
      );
      expect(outcome.state, MutationState.observed);
      expect(outcome.write.result!.data!.editBook.id, '42');
      expect(outcome.write.result!.errors.single.message, 'Incomplete');
      expect(outcome.read!.result!.data!.book?.status, Status.PUBLISHED);
    },
  );

  test('only an expired session before handoff prompts sign-in', () async {
    final expired = SessionExpired();
    for (final (error, next) in [
      (expired, NextStep.signIn),
      (StateError('Missing headers'), NextStep.fixRequest),
    ]) {
      final result = await _attempt(
        () => http.Response('', 401),
        headerError: error,
      );
      expect(result, (
        stage: GraphQLRequestStage.beforeSend,
        status: null,
        retryAfter: null,
        next: next,
      ));
    }
    expect(
      await _attempt(() => throw expired, read: () => http.Response('', 401)),
      (
        stage: GraphQLRequestStage.inFlight,
        status: null,
        retryAfter: null,
        next: NextStep.keepPending,
      ),
    );
  });

  test('matching mutation data confirms the edit without a read', () async {
    expect(await _attempt(() => http.Response(_edit, 200)), (
      stage: GraphQLRequestStage.response,
      status: 200,
      retryAfter: null,
      next: NextStep.showConfirmedEdit,
    ));
  });

  test(
    'an ambiguous edit gets one read and preserves its own HTTP status',
    () async {
      for (final (body, status) in [
        ('{"data":', 200),
        ('{"data":{"editBook":$_published},$_partial}', 200),
        (_edit.replaceFirst('42', '99'), 200),
        (_edit.replaceFirst('"revision":8', '"revision":7'), 200),
        (_edit.replaceFirst('"revision":8', '"revision":null'), 200),
        (_edit.replaceFirst('PUBLISHED', 'DRAFT'), 200),
        (_edit, 503),
      ]) {
        expect(
          await _attempt(
            () => http.Response(body, status, headers: _graphql),
            read: () => http.Response(_snapshot, 200),
          ),
          (
            stage: GraphQLRequestStage.response,
            status: status,
            retryAfter: null,
            next: NextStep.showObservedState,
          ),
        );
      }
    },
  );

  test('a timed-out edit can take effect without a reply', () async {
    final late = Completer<http.Response>();
    var writes = 0;
    final result = await _attempt(
      () {
        writes++;
        return late.future;
      },
      read: () => http.Response(_snapshot, 200),
      requestTimeout: _short,
    );
    expect(result, (
      stage: GraphQLRequestStage.inFlight,
      status: null,
      retryAfter: null,
      next: NextStep.showObservedState,
    ));
    late.complete(http.Response(_edit, 200));
    await Future<void>.delayed(Duration.zero);
    expect(writes, 1);
  });

  test(
    'a stale, partial, missing or failed read leaves the edit pending',
    () async {
      for (final read in <_Reply>[
        () => http.Response(_snapshot.replaceFirst('PUBLISHED', 'DRAFT'), 200),
        () => http.Response(_snapshot.replaceFirst('PUBLISHED', 'FUTURE'), 200),
        () => http.Response(_snapshot.replaceFirst('42', '99'), 200),
        for (final revision in [6, 7, null])
          () => http.Response(
            _snapshot.replaceFirst('"revision":8', '"revision":$revision'),
            200,
          ),
        () => http.Response('{"data":{"book":$_published},$_partial}', 200),
        () => http.Response('{"data":{"book":null}}', 200),
        () => http.Response(_snapshot, 503, headers: _graphql),
        () => throw http.ClientException('offline'),
      ]) {
        expect(
          await _attempt(() => throw http.ClientException('lost'), read: read),
          (
            stage: GraphQLRequestStage.inFlight,
            status: null,
            retryAfter: null,
            next: NextStep.keepPending,
          ),
        );
      }
    },
  );

  test('a separate read deadline bounds reconciliation', () async {
    final late = Completer<http.Response>();
    final result = await _attempt(
      () => http.Response('', 502),
      read: () => late.future,
      readTimeout: _short,
    ).timeout(const Duration(seconds: 3));
    expect(result, (
      stage: GraphQLRequestStage.response,
      status: 502,
      retryAfter: null,
      next: NextStep.keepPending,
    ));
    late.complete(http.Response(_snapshot, 200));
  });

  test('validate both deadlines before any write', () async {
    await expectLater(
      _attempt(() => http.Response(_edit, 200), writeTimeout: Duration.zero),
      throwsArgumentError,
    );
    await expectLater(
      _attempt(() => http.Response(_edit, 200), readTimeout: Duration.zero),
      throwsArgumentError,
    );
  });
}
