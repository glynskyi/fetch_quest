import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

typedef Publication = MutationOutcome<EditBookData, GetBookData>;

/// One submit action. This account owns the client and its credentials.
final class PublishBook(final GraphQLClient client) {
  StreamIterator<Publication>? _recovery;
  String? _message;
  bool _signedOut = false;
  bool _submitted = false;

  /// Render only the active account's message, even for the same book ID.
  String? get message => _message;

  String _describe(Publication result) {
    final delay = result.read?.retryAfter;
    final seconds =
        ((delay?.inMicroseconds ?? 0) / Duration.microsecondsPerSecond).ceil();
    return switch (result.state) {
      MutationState.confirmed => 'Your edit was confirmed.',
      MutationState.observed => 'The book is published.',
      MutationState.notSent => 'The edit was not sent.',
      MutationState.rejected => 'The edit was rejected.',
      MutationState.uncertain when seconds > 0 =>
        'Pending. Wait at least ${seconds}s before refreshing.',
      MutationState.uncertain => 'Pending.',
    };
  }

  /// Call before replacing the account. This cannot undo a write already sent.
  Future<void> signOut() async {
    _signedOut = true;
    _message = null;
    client.close();
    await _recovery?.cancel();
  }

  /// A null result means this session ended while we were waiting.
  Future<Publication?> submit({
    required String id,
    required int previousRevision,
    Duration fallbackBackoff = const Duration(seconds: 30),
  }) async {
    if (_signedOut || _submitted) throw StateError('This action has ended.');
    if (fallbackBackoff <= Duration.zero) {
      throw ArgumentError.value(fallbackBackoff, 'fallbackBackoff');
    }
    _submitted = true;
    _message = 'Pending.';

    bool published(FragmentBookSummary? book) =>
        book?.id == id &&
        book?.status == Status.PUBLISHED &&
        (book?.revision ?? previousRevision) > previousRevision;

    final query = GetBook(id: id);
    bool matches(GetBookData data) => published(data.book);
    var outcome = await reconcileMutation(
      client,
      EditBook(
        id: id,
        patch: const BookPatch(status: Optional.value(Status.PUBLISHED)),
      ),
      query: query,
      // This API has no error code that guarantees the edit was rejected.
      isRejected: (_) => false,
      confirms: (data) => published(data.editBook),
      matches: matches,
    );
    if (_signedOut) return null;
    if (outcome.canRecover) {
      final recovery = StreamIterator(
        outcome.recoverAfterBackoff(
          client,
          query: query,
          matches: matches,
          fallbackBackoff: fallbackBackoff,
        ),
      );
      _recovery = recovery;
      try {
        if (!await recovery.moveNext()) return null;
        outcome = recovery.current;
      } finally {
        await recovery.cancel();
        _recovery = null;
      }
      if (_signedOut) return null;
    }
    _message = _describe(outcome);
    return outcome;
  }
}

Future<void> main() async {
  const data =
      '"data":{"book":{"id":"42","label":"A Small Planet",'
      '"revision":8,"subtitle":null,"status":"PUBLISHED","authors":[]}}';
  final httpClient = MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    if (body['operationName'] == 'EditBook') return http.Response('', 429);
    return switch (request.headers['authorization']) {
      'Bearer complete' => http.Response('{$data}', 200),
      'Bearer partial' => http.Response(
        '{$data,"errors":[{"message":"Subtitle unavailable",'
        '"path":["book","subtitle"]}]}',
        200,
      ),
      'Bearer new' => http.Response('', 429, headers: {'Retry-After': '45'}),
      _ => throw StateError('Unexpected account'),
    };
  });

  PublishBook session(String account, {Future<String> Function()? refresh}) =>
      PublishBook(
        GraphQLClient.http(
          Uri.https('books.example', '/graphql'),
          client: httpClient,
          requestHeaders: (request) async {
            final token = request.operationName == 'GetBook' && refresh != null
                ? await refresh()
                : account;
            return {'Authorization': 'Bearer $token'};
          },
        ),
      );

  Future<Publication?> submit(PublishBook action) => action.submit(
    id: '42',
    previousRevision: 7,
    fallbackBackoff: const Duration(milliseconds: 10), // Offline demo only.
  );

  try {
    for (final account in ['complete', 'partial']) {
      final action = session(account);
      try {
        final result = (await submit(action))!;
        print(
          'Edit HTTP ${result.write.statusCode}, $account read. ${action.message}',
        );
      } finally {
        await action.signOut();
      }
    }

    final refreshing = Completer<void>();
    final token = Completer<String>();
    var current = session(
      'old',
      refresh: () {
        refreshing.complete();
        return token.future;
      },
    );
    final previous = submit(current);
    await refreshing.future;
    await current.signOut();

    current = session('new');
    try {
      final result = (await submit(current))!;
      token.complete('old');
      if (await previous != null) throw StateError('Stale result');
      print('Signed out. Late credentials were ignored.');
      print(
        'New account, read HTTP ${result.read?.statusCode}. ${current.message}',
      );
    } finally {
      await current.signOut();
    }
  } finally {
    httpClient.close();
  }
}
