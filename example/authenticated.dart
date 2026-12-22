import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

/// Use one instance per signed-in session. Your sign-in library decides
/// whether to reuse the current token or refresh it.
final class SessionHeaders(final Future<String> Function() readFreshToken) {
  Future<String>? _pending;

  Future<Map<String, String>> call(GraphQLRequest request) async {
    // Concurrent operations share the lookup, including refresh failures.
    final token = await (_pending ??= readFreshToken().whenComplete(() {
      _pending = null;
    }));
    return {'Authorization': 'Bearer $token'};
  }
}

Future<void> main() async {
  var lookups = 0;
  var writes = 0;
  final session = SessionHeaders(() async => 'demo-${++lookups}');
  // This example never contacts a server. Replace the mock with your client.
  final httpClient = MockClient((request) async {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    final editing = body['operationName'] == 'EditBook';
    final expected = editing ? 'Bearer demo-2' : 'Bearer demo-1';
    if (request.headers['authorization'] != expected) {
      throw StateError('Unexpected token generation.');
    }
    if (editing) {
      writes++;
      return http.Response('Session expired', 401);
    }
    return http.Response(
      jsonEncode({
        'data': {'book': null},
        'errors': [
          {
            'message': 'Book unavailable',
            'path': ['book'],
          },
        ],
      }),
      200,
    );
  });
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
    requestHeaders: session.call,
    requestTimeout: const Duration(seconds: 10),
  );

  try {
    final results = await Future.wait([
      client.execute(const GetBook(id: '42')),
      client.execute(const GetBook(id: '43')),
    ]);
    for (final result in results) {
      for (final error in result.errors) {
        print(error.message);
      }
    }
    try {
      await client.execute(
        const EditBook(
          id: '42',
          patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
        ),
        timeout: const Duration(seconds: 5),
      );
    } on GraphQLTransportException catch (error) {
      if (error.statusCode != 401) rethrow;
      print('Sign in again before submitting another edit.');
    }
    if (lookups != 2 || writes != 1) throw StateError('Unexpected call count.');
    print('Two concurrent reads shared one lookup. One edit was sent.');
  } finally {
    client.close();
    httpClient.close();
  }
}
