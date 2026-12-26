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
  keepPending,
}

// Stage and HTTP status always describe the original mutation.
typedef Outcome = ({GraphQLRequestStage? stage, int? status, NextStep next});

const _edit = EditBook(
  id: '42',
  patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
);

bool _published(FragmentBookSummary? book) =>
    book?.id == _edit.id && book?.status == Status.PUBLISHED;

/// Try one edit. If its outcome is uncertain, read the same book once.
Future<Outcome> publishBook(
  GraphQLClient client, {
  Duration? writeTimeout,
  Duration readTimeout = const Duration(seconds: 5),
}) async {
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
    confirms: (data) => _published(data.editBook),
    matches: (data) => _published(data.book),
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
    MutationState.uncertain => NextStep.keepPending,
  };
  return (stage: write.stage, status: write.statusCode, next: next);
}

enum _Scenario {
  expiredSession,
  invalidEdit,
  refusedConnection,
  lostReply,
  timeoutAfterWrite,
  brokenJson,
  success,
}

Future<void> main() async {
  for (final scenario in _Scenario.values) {
    // Only the mock knows whether the server actually applied the edit.
    var writes = 0;
    var reads = 0;
    final httpClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      if (body['operationName'] == 'GetBook') {
        reads++;
        final status = writes > 0 ? 'PUBLISHED' : 'DRAFT';
        return http.Response(
          '{"data":{"book":{"id":"42","label":"A Small Planet",'
          '"subtitle":null,"status":"$status","authors":[]}}}',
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
      writes++;
      if (scenario == _Scenario.lostReply) {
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
        '"subtitle":null,"status":"PUBLISHED"}}}',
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
        writeTimeout: const Duration(milliseconds: 100),
      ); // Offline demo only.
      print(
        '${scenario.name}: ${outcome.stage?.name}, HTTP ${outcome.status}, '
        'mock writes $writes, reads $reads -> ${outcome.next.name}',
      );
    } finally {
      client.close();
      httpClient.close();
    }
  }
}
