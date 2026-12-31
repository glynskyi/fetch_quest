import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'books.g.dart';

// GetBook and EditBook both spread BookSummary, so one helper accepts either.
String summary(FragmentBookSummary book) =>
    '${book.label} (${book.status.value})';

Future<void> main() async {
  // Remove the injected client and set a real endpoint to use your server.
  final httpClient = MockClient(_serve);
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
  );

  try {
    final result = await client.execute(const GetBook(id: '42'));
    for (final error in result.errors) {
      print(error.message);
    }
    if (result.data?.book case final book?) {
      final authors = book.authors.map((author) => author.name).join(', ');
      print(authors.isEmpty ? summary(book) : '${summary(book)} by $authors');
    }

    // Send an explicit null to clear the subtitle. Leave tags absent.
    final updated = await client.execute(
      const EditBook(
        id: '42',
        patch: BookPatch(
          subtitle: Optional.value(null),
          status: Optional.value(Status.PUBLISHED),
        ),
      ),
    );
    if (updated.data?.editBook case final book?) print(summary(book));
  } finally {
    client.close();
    httpClient.close(); // The caller owns an injected HTTP client.
  }
}

Future<http.Response> _serve(http.Request request) async {
  final body = jsonDecode(request.body) as Map<String, Object?>;
  final variables = body['variables'] as Map<String, Object?>;
  final book = {
    'id': variables['id'],
    'label': 'A Small Planet',
    'revision': null,
  };
  final data = switch (body['operationName']) {
    'GetBook' => {
      'book': {
        ...book,
        'subtitle': 'Field Notes',
        'status': 'DRAFT',
        'authors': [
          {'name': 'Ada Green'},
        ],
      },
    },
    'EditBook' => {
      'editBook': {...book, ...variables['patch'] as Map<String, Object?>},
    },
    _ => throw StateError('Unknown operation'),
  };
  return http.Response(
    jsonEncode({'data': data}),
    200,
    headers: {'content-type': 'application/graphql-response+json'},
  );
}
