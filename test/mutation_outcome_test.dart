import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/mutation_outcome.dart'
    show NextStep, Outcome, SessionExpired, publishBook;

const _published = '{"id":"42","label":"A","status":"PUBLISHED","authors":[]}';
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
    return await publishBook(client, readTimeout: readTimeout);
  } finally {
    // Assert outside the mock so a failed assertion cannot be caught as a
    // transport failure by the reconciliation logic.
    expect(sends.map((body) => body['operationName']), [
      if (headerError == null && readTimeout > Duration.zero) 'EditBook',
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
        next: next,
      ));
    }
    expect(
      await _attempt(() => throw expired, read: () => http.Response('', 401)),
      (
        stage: GraphQLRequestStage.inFlight,
        status: null,
        next: NextStep.keepPending,
      ),
    );
  });

  test('matching mutation data confirms the edit without a read', () async {
    expect(await _attempt(() => http.Response(_edit, 200)), (
      stage: GraphQLRequestStage.response,
      status: 200,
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
      next: NextStep.keepPending,
    ));
    late.complete(http.Response(_snapshot, 200));
  });

  test('validate the recovery deadline before any write', () async {
    await expectLater(
      _attempt(() => http.Response(_edit, 200), readTimeout: Duration.zero),
      throwsArgumentError,
    );
  });
}
