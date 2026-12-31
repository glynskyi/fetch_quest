import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/delayed_read.dart' as demo;

void main() {
  const short = Duration(milliseconds: 1);
  const book =
      '{"id":"42","revision":8,"label":"A","subtitle":null,'
      '"status":"PUBLISHED","authors":[]}';
  const edit = ('Bearer demo', 'EditBook', '42');
  const read = ('Bearer demo', 'GetBook', '42');
  final requests = <(String?, Object?, Object?)>[];
  setUp(requests.clear);

  demo.PublishBook actionFor(
    Future<http.Response> Function() write, {
    String account = 'demo',
    Future<http.Response> Function()? read,
    Future<String> Function()? authorizeRead,
  }) {
    final transport = MockClient((request) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      final variables = body['variables'] as Map<String, Object?>;
      final name = body['operationName'];
      requests.add((request.headers['authorization'], name, variables['id']));
      return name == 'EditBook' ? write() : read!();
    });
    final client = GraphQLClient.http(
      Uri.https('books.example', '/graphql'),
      client: transport,
      requestHeaders: (request) async {
        final token =
            request.operationName == 'GetBook' && authorizeRead != null
            ? await authorizeRead()
            : account;
        return {'Authorization': 'Bearer $token'};
      },
    );
    addTearDown(transport.close);
    final action = demo.PublishBook(client);
    addTearDown(action.signOut);
    return action;
  }

  test(
    'the offline example reports only the current account’s state',
    () async {
      await expectLater(
        demo.main,
        prints(
          'Edit HTTP 429, complete read. The book is published.\n'
          'Edit HTTP 429, partial read. Pending.\n'
          'Signed out. Late credentials were ignored.\n'
          'New account, read HTTP 429. Pending. Wait at least 45s before refreshing.\n',
        ),
      );
    },
  );

  test('invalid fallback fails before sending the edit', () async {
    final action = actionFor(() async => http.Response('', 429));
    await expectLater(
      action.submit(
        id: '42',
        previousRevision: 7,
        fallbackBackoff: Duration.zero,
      ),
      throwsArgumentError,
    );
    expect(action.message, isNull);
    expect(requests, isEmpty);
  });

  for (final revision in [7, 8]) {
    test('429 with no hint, then a book at revision $revision', () async {
      final action = actionFor(
        () async => http.Response('', 429),
        read: () async => http.Response(
          '{"data":{"book":{"id":"42","revision":$revision,"label":"A",'
          '"subtitle":null,"status":"PUBLISHED","authors":[]}}}',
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
      expect(
        action.message,
        revision == 8 ? 'The book is published.' : 'Pending.',
      );
      expect(requests, [edit, read]);
    });
  }

  test('matching partial data leaves the edit pending', () async {
    final action = actionFor(
      () async => http.Response('', 429),
      read: () async => http.Response(
        '{"data":{"book":$book},"errors":[{"message":"Unavailable",'
        '"path":["book","subtitle"]}]}',
        200,
      ),
    );
    final result = await action.submit(
      id: '42',
      previousRevision: 7,
      fallbackBackoff: short,
    );
    expect(result!.state, MutationState.uncertain);
    expect(result.write.statusCode, 429);
    expect(result.read!.statusCode, 200);
    expect(result.read!.result!.data!.book!.revision, 8);
    expect(result.read!.result!.errors.single.path, ['book', 'subtitle']);
    expect(result.canRecover, isFalse);
    expect(action.message, 'Pending.');
    expect(requests, [edit, read]);
  });

  test('a second 429 keeps the read delay without retrying', () async {
    final action = actionFor(
      () async => http.Response('', 429, headers: {'Retry-After': '0'}),
      read: () async => http.Response('', 429, headers: {'Retry-After': '45'}),
    );
    final result = await action.submit(
      id: '42',
      previousRevision: 7,
      fallbackBackoff: short,
    );
    expect(result!.state, MutationState.uncertain);
    expect(result.write.statusCode, 429);
    expect(result.write.retryAfter, Duration.zero);
    expect(result.read!.statusCode, 429);
    expect(result.read!.retryAfter, const Duration(seconds: 45));
    expect(result.canRecover, isFalse);
    expect(action.message, 'Pending. Wait at least 45s before refreshing.');
    expect(requests, [edit, read]);
  });

  for (final status in [429, 503]) {
    test('sign-out before a late $status prevents a read', () async {
      final sent = Completer<void>();
      final reply = Completer<http.Response>();
      final action = actionFor(() {
        sent.complete();
        return reply.future;
      });
      final result = action.submit(id: '42', previousRevision: 7);
      await sent.future;
      await action.signOut();
      reply.complete(http.Response('', status));
      expect(await result, isNull);
      expect(action.message, isNull);
      expect(requests, [edit]);
    });
  }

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
    expect(requests, [edit]);
  });

  for (final duringLookup in [true, false]) {
    final late = duringLookup ? 'credentials' : 'matching reply';
    test('late $late cannot publish the new account’s book', () async {
      final started = Completer<void>();
      final credentials = Completer<String>();
      final reply = Completer<http.Response>();
      final previous = actionFor(
        () async => http.Response('', 429),
        account: 'old',
        authorizeRead: duringLookup
            ? () {
                started.complete();
                return credentials.future;
              }
            : null,
        read: () {
          if (!duringLookup) started.complete();
          return reply.future;
        },
      );
      final result = previous.submit(
        id: '42',
        previousRevision: 7,
        fallbackBackoff: short,
      );
      await started.future;
      expect(previous.message, 'Pending.');
      await previous.signOut();
      expect(await result, isNull);

      final current = actionFor(
        () async => http.Response('', 429),
        account: 'new',
        read: () async =>
            http.Response('', 429, headers: {'Retry-After': '12'}),
      );
      expect(current.client, isNot(same(previous.client)));
      await current.submit(
        id: '42',
        previousRevision: 7,
        fallbackBackoff: short,
      );
      const pending = 'Pending. Wait at least 12s before refreshing.';
      expect(current.message, pending);

      // Both accounts edited book 42. A late match would overwrite Pending.
      credentials.complete('old');
      reply.complete(http.Response('{"data":{"book":$book}}', 200));
      await Future<void>.delayed(Duration.zero);
      expect(previous.message, isNull);
      expect(current.message, pending);
      expect(requests, [
        ('Bearer old', 'EditBook', '42'),
        if (!duringLookup) ('Bearer old', 'GetBook', '42'),
        ('Bearer new', 'EditBook', '42'),
        ('Bearer new', 'GetBook', '42'),
      ]);
    });
  }
}
