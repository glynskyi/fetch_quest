import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/mutation_outcome.dart'
    show NextStep, Outcome, SessionExpired, publishBook;

Future<Outcome> attempt(
  http.Response Function() respond, {
  Object? headerError,
}) async {
  var sends = 0;
  final httpClient = MockClient((_) async {
    sends++;
    return respond();
  });
  addTearDown(httpClient.close);
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
    requestHeaders: (_) {
      if (headerError != null) throw headerError;
      return const {};
    },
  );
  addTearDown(client.close);

  final outcome = await publishBook(client);
  expect(sends, headerError == null ? 1 : 0);
  return outcome;
}

void main() {
  test('only an expired session before handoff prompts sign-in', () async {
    final expired = SessionExpired();
    for (final (error, next) in [
      (expired, NextStep.signIn),
      (StateError('Missing headers'), NextStep.fixRequest),
    ]) {
      final result = await attempt(
        () => http.Response('', 401),
        headerError: error,
      );
      expect(result, (
        stage: GraphQLRequestStage.beforeSend,
        status: null,
        next: next,
      ));
    }
    expect(await attempt(() => throw expired), (
      stage: GraphQLRequestStage.inFlight,
      status: null,
      next: NextStep.checkServer,
    ));
  });

  test('HTTP 200 alone cannot confirm publication', () async {
    const data =
        '"data":{"editBook":{"id":"42","label":"A","status":"PUBLISHED"}}';
    for (final (body, next) in [
      ('{"data":', NextStep.checkServer),
      (
        '{$data,"errors":[{"message":"Incomplete edit"}]}',
        NextStep.checkServer,
      ),
      ('{$data}', NextStep.showPublished),
    ]) {
      expect(await attempt(() => http.Response(body, 200)), (
        stage: GraphQLRequestStage.response,
        status: 200,
        next: next,
      ));
    }
  });
}
