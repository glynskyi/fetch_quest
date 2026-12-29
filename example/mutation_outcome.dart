import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

final class SessionExpired implements Exception {}

enum NextStep {
  signIn,
  fixRequest,
  showConfirmedEdit,
  showObservedState,
  waitBeforeReading,
  keepPending,
}

// Stage and HTTP status always describe the original mutation.
typedef Outcome = ({
  GraphQLRequestStage? stage,
  int? status,
  Duration? retryAfter,
  NextStep next,
});

const _edit = EditBook(
  id: '42',
  patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
);

/// Try one edit and read the same book at most once to check the outcome.
Future<Outcome> publishBook(
  GraphQLClient client, {
  required int previousRevision,
  Duration? writeTimeout,
  Duration readTimeout = const Duration(seconds: 5),
}) async {
  // This server advances the book's revision on every edit.
  bool published(FragmentBookSummary? book) {
    final revision = book?.revision;
    return book != null &&
        book.id == _edit.id &&
        book.status == Status.PUBLISHED &&
        revision != null &&
        revision > previousRevision;
  }

  final outcome = await reconcileMutation(
    client,
    _edit,
    query: GetBook(id: _edit.id),
    // This server uses this code only for errors before execution.
    isRejected: (result) =>
        result.data == null &&
        result.errors.any(
          (error) => error.extensions?['code'] == 'GRAPHQL_VALIDATION_FAILED',
        ),
    confirms: (data) => published(data.editBook),
    matches: (data) => published(data.book),
    writeTimeout: writeTimeout,
    readTimeout: readTimeout,
  );
  final write = outcome.write;
  final error = write.exception;
  final next = switch (outcome.state) {
    MutationState.notSent
        when error is GraphQLTransportException &&
            error.cause is SessionExpired =>
      NextStep.signIn,
    MutationState.notSent || MutationState.rejected => NextStep.fixRequest,
    MutationState.confirmed => NextStep.showConfirmedEdit,
    // Another writer may have published it. Avoid one-time side effects.
    MutationState.observed => NextStep.showObservedState,
    // Let the application schedule a read after the server's delay.
    MutationState.uncertain when outcome.read == null =>
      NextStep.waitBeforeReading,
    MutationState.uncertain => NextStep.keepPending,
  };
  return (
    stage: write.stage,
    status: write.statusCode,
    retryAfter: outcome.read?.retryAfter ?? write.retryAfter,
    next: next,
  );
}

enum _Scenario {
  expiredSession,
  invalidEdit,
  rateLimited,
  refusedConnection,
  lostReply,
  staleRead,
  timeoutAfterWrite,
  brokenJson,
  success,
}

Future<void> main() async {
  const previousRevision = 7;
  for (final scenario in _Scenario.values) {
    // Only the mock knows whether the server actually applied the edit.
    var writes = 0;
    var reads = 0;
    final httpClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      if (body['operationName'] == 'GetBook') {
        reads++;
        final status = writes > 0 ? 'PUBLISHED' : 'DRAFT';
        final revision = scenario == _Scenario.staleRead
            ? previousRevision - 1
            : previousRevision + writes;
        return http.Response(
          '{"data":{"book":{"id":"42","label":"A Small Planet",'
          '"revision":$revision,"subtitle":null,"status":"$status","authors":[]}}}',
          200,
        );
      }
      if (scenario == _Scenario.invalidEdit) {
        return http.Response(
          '{"errors":[{"message":"Invalid edit",'
          '"extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}',
          200,
        );
      }
      if (scenario == _Scenario.refusedConnection) {
        throw http.ClientException('Connection failed');
      }
      if (scenario == _Scenario.rateLimited) {
        return http.Response('', 429, headers: {'retry-after': '30'});
      }
      writes++;
      if (scenario == _Scenario.lostReply || scenario == _Scenario.staleRead) {
        throw http.ClientException('Connection failed');
      }
      if (scenario == _Scenario.timeoutAfterWrite) {
        return Completer<http.Response>().future;
      }
      if (scenario == _Scenario.brokenJson) {
        return http.Response('{"data":', 200);
      }
      return http.Response(
        '{"data":{"editBook":{"id":"42","label":"A Small Planet",'
        '"revision":${previousRevision + writes},"subtitle":null,"status":"PUBLISHED"}}}',
        200,
      );
    });
    final client = GraphQLClient.http(
      Uri.https('books.example', '/graphql'),
      client: httpClient,
      requestHeaders: (_) {
        if (scenario == _Scenario.expiredSession) throw SessionExpired();
        return const {};
      },
    );
    try {
      final outcome = await publishBook(
        client,
        previousRevision: previousRevision,
        writeTimeout: const Duration(milliseconds: 100),
      ); // Offline demo only.
      print(
        '${scenario.name}: ${outcome.stage?.name}, HTTP ${outcome.status}, '
        'mock writes $writes, reads $reads -> ${outcome.next.name}'
        '${outcome.retryAfter == null ? '' : ' after ${outcome.retryAfter}'}',
      );
    } finally {
      client.close();
      httpClient.close();
    }
  }
}
