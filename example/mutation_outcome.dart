import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

final class SessionExpired implements Exception {}

enum NextStep { signIn, fixRequest, checkServer, showPublished }

typedef Outcome = ({GraphQLRequestStage? stage, int? status, NextStep next});

Outcome _failure(GraphQLRequestStage? stage, int? status, Object? cause) {
  // Only a known failure before handoff rules out delivery of this attempt.
  final next = switch (stage) {
    GraphQLRequestStage.beforeSend when cause is SessionExpired =>
      NextStep.signIn,
    GraphQLRequestStage.beforeSend => NextStep.fixRequest,
    _ => NextStep.checkServer,
  };
  return (stage: stage, status: status, next: next);
}

Future<Outcome> publishBook(GraphQLClient client) async {
  const edit = EditBook(
    id: '42',
    patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
  );
  try {
    final result = await client.execute(edit);
    final book = result.data?.editBook;
    final confirmed =
        result.errors.isEmpty &&
        book?.id == edit.id &&
        book?.status == Status.PUBLISHED;
    return (
      stage: GraphQLRequestStage.response,
      status: result.statusCode,
      next: confirmed ? NextStep.showPublished : NextStep.checkServer,
    );
  } on GraphQLTransportException catch (error) {
    return _failure(error.requestStage, error.statusCode, error.cause);
  } on GraphQLProtocolException catch (error) {
    return _failure(error.requestStage, error.statusCode, error.cause);
  }
}

enum _Scenario {
  expiredSession,
  refusedConnection,
  lostReply,
  brokenJson,
  success,
}

Future<void> main() async {
  for (final scenario in _Scenario.values) {
    // Only the mock knows whether the server actually applied the edit.
    var writes = 0;
    final httpClient = MockClient((_) async {
      if (scenario == _Scenario.refusedConnection) {
        throw http.ClientException('Connection failed');
      }
      writes++;
      if (scenario == _Scenario.lostReply) {
        throw http.ClientException('Connection failed');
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
      final outcome = await publishBook(client);
      print(
        '${scenario.name}: ${outcome.stage?.name}, HTTP ${outcome.status}, '
        'mock writes $writes -> ${outcome.next.name}',
      );
    } finally {
      client.close();
      httpClient.close();
    }
  }
}
