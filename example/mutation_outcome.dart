import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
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

bool _published(GraphQLResult<Object?> result, FragmentBookSummary? book) {
  final status = result.statusCode;
  if (status != null && (status < 200 || status >= 300)) return false;
  return result.errors.isEmpty &&
      book?.id == _edit.id &&
      book?.status == Status.PUBLISHED;
}

Outcome _failure(GraphQLRequestStage? stage, int? status, Object? cause) {
  // Only a known failure before handoff rules out delivery of this attempt.
  final next = switch (stage) {
    GraphQLRequestStage.beforeSend when cause is SessionExpired =>
      NextStep.signIn,
    GraphQLRequestStage.beforeSend => NextStep.fixRequest,
    _ => NextStep.keepPending,
  };
  return (stage: stage, status: status, next: next);
}

Future<Outcome> _attempt(GraphQLClient client) async {
  try {
    final result = await client.execute(_edit);
    return (
      stage: GraphQLRequestStage.response,
      status: result.statusCode,
      next: _published(result, result.data?.editBook)
          ? NextStep.showConfirmedEdit
          : NextStep.keepPending,
    );
  } on GraphQLTransportException catch (error) {
    return _failure(error.requestStage, error.statusCode, error.cause);
  } on GraphQLProtocolException catch (error) {
    return _failure(error.requestStage, error.statusCode, error.cause);
  }
}

/// Try one edit. If its outcome is uncertain, read the same book once.
Future<Outcome> publishBook(
  GraphQLClient client, {
  Duration readTimeout = const Duration(seconds: 5),
}) async {
  if (readTimeout <= Duration.zero) {
    throw ArgumentError.value(readTimeout, 'readTimeout', 'Must be positive.');
  }
  final attempt = await _attempt(client);
  if (attempt.next != NextStep.keepPending) return attempt;

  try {
    final result = await client.execute(
      GetBook(id: _edit.id),
      timeout: readTimeout,
    );
    // Another writer may have published it. Never credit this edit or
    // trigger one-time side effects based on a snapshot.
    if (_published(result, result.data?.book)) {
      return (
        stage: attempt.stage,
        status: attempt.status,
        next: NextStep.showObservedState,
      );
    }
    // A draft may be stale or the original edit may still be running.
    return attempt;
  } on GraphQLTransportException {
    return attempt;
  } on GraphQLProtocolException {
    return attempt;
  }
}

enum _Scenario {
  expiredSession,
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
      requestTimeout: const Duration(milliseconds: 100), // Offline demo only.
      requestHeaders: (_) {
        if (scenario == _Scenario.expiredSession) throw SessionExpired();
        return const {};
      },
    );
    try {
      final outcome = await publishBook(client);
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
