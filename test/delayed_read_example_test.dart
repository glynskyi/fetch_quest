import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/delayed_read.dart' show PublishBook;

void main() {
  const short = Duration(milliseconds: 1);
  late List<Object?> operations;

  PublishBook actionFor(
    Future<http.Response> Function() write, {
    Future<http.Response> Function()? read,
    Future<void> Function()? authorizeRead,
  }) {
    operations = [];
    final transport = MockClient((request) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      operations.add(body['operationName']);
      return operations.length == 1 ? write() : read!();
    });
    final client = GraphQLClient.http(
      Uri.https('books.example', '/graphql'),
      client: transport,
      requestHeaders: (request) async {
        if (request.operationName == 'GetBook') await authorizeRead?.call();
        return const {};
      },
    );
    addTearDown(transport.close);
    addTearDown(client.close);
    final action = PublishBook(client);
    addTearDown(action.signOut);
    return action;
  }

  for (final revision in [7, 8]) {
    test('429 with no hint, then a book at revision $revision', () async {
      final action = actionFor(
        () async => http.Response('', 429),
        read: () async => http.Response(
          '{"data":{"book":{"id":"42","revision":$revision,"label":"A",'
          '"status":"PUBLISHED","authors":[]}}}',
          200,
        ),
      );
      final result = await action.submit(
        id: '42',
        previousRevision: 7,
        fallbackBackoff: short,
      );
      expect(result!.write.statusCode, 429);
      expect(result.read!.statusCode, 200);
      expect(
        result.state,
        revision == 8 ? MutationState.observed : MutationState.uncertain,
      );
      await expectLater(
        action.submit(id: '42', previousRevision: 7),
        throwsStateError,
      );
      expect(operations, ['EditBook', 'GetBook']);
    });
  }

  test('sign-out before a late 429 prevents scheduling a read', () async {
    final sent = Completer<void>();
    final reply = Completer<http.Response>();
    final action = actionFor(() {
      sent.complete();
      return reply.future;
    });
    final result = action.submit(id: '42', previousRevision: 7);
    await sent.future;
    await action.signOut();
    reply.complete(http.Response('', 429));
    expect(await result, isNull);
    expect(operations, ['EditBook']);
  });

  test('sign-out cancels a server-requested delay', () async {
    final sent = Completer<void>();
    final action = actionFor(() async {
      sent.complete();
      return http.Response('', 503, headers: {'Retry-After': '60'});
    });
    final result = action.submit(id: '42', previousRevision: 7);
    await sent.future;
    await Future<void>.delayed(Duration.zero);
    await action.signOut();
    expect(await result, isNull);
    expect(operations, ['EditBook']);
  });

  test('credentials arriving after sign-out cannot start a read', () async {
    final started = Completer<void>();
    final credentials = Completer<void>();
    final action = actionFor(
      () async => http.Response('', 429),
      authorizeRead: () {
        started.complete();
        return credentials.future;
      },
    );
    final result = action.submit(
      id: '42',
      previousRevision: 7,
      fallbackBackoff: short,
    );
    await started.future;
    await action.signOut();
    expect(await result, isNull);
    credentials.complete();
    await Future<void>.delayed(Duration.zero);
    expect(operations, ['EditBook']);
  });
}
