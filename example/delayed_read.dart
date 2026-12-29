import 'dart:async';
import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/reconciliation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

typedef Publication = MutationOutcome<EditBookData, GetBookData>;

/// One submit action. Keep the client and its credentials bound to one account.
final class PublishBook(final GraphQLClient client) {
  StreamIterator<Publication>? _recovery;
  bool _signedOut = false;
  bool _submitted = false;

  /// Call before replacing the account. This cannot undo a write already sent.
  Future<void> signOut() async {
    _signedOut = true;
    await _recovery?.cancel();
  }

  /// A null result means this session ended while we were waiting.
  Future<Publication?> submit({
    required String id,
    required int previousRevision,
    Duration fallbackBackoff = const Duration(seconds: 30),
  }) async {
    if (_signedOut || _submitted) throw StateError('This action has ended.');
    _submitted = true;

    bool published(FragmentBookSummary? book) =>
        book?.id == id &&
        book?.status == Status.PUBLISHED &&
        (book?.revision ?? previousRevision) > previousRevision;

    final query = GetBook(id: id);
    bool matches(GetBookData data) => published(data.book);
    final outcome = await reconcileMutation(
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
    if (!outcome.canRecover) return outcome;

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
      if (!await recovery.moveNext() || _signedOut) return null;
      return recovery.current;
    } finally {
      await recovery.cancel();
      _recovery = null;
    }
  }
}

Future<void> main() async {
  final httpClient = MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    return switch (body['operationName']) {
      'EditBook' => http.Response('', 429),
      'GetBook' => http.Response(
        '{"data":{"book":{"id":"42","label":"A Small Planet",'
        '"revision":8,"subtitle":null,"status":"PUBLISHED","authors":[]}}}',
        200,
      ),
      _ => throw StateError('Unexpected operation'),
    };
  });
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
  );
  final action = PublishBook(client);
  try {
    final result = await action.submit(
      id: '42',
      previousRevision: 7,
      fallbackBackoff: const Duration(milliseconds: 10), // Offline demo only.
    );
    if (result != null) {
      print('Edit HTTP ${result.write.statusCode}, read ${result.state.name}');
    }
  } finally {
    await action.signOut();
    client.close();
    httpClient.close();
  }
}
