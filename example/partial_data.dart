import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ktx/collections.dart';

const _readingList = '''
  query ReadingList {
    featured: book(id: "1") { title }
    next: book(id: "2") { title }
    archive: book(id: "3") { title }
  }
''';

/// Each alias is a separate panel. Keep the panels that loaded successfully.
Future<GraphQLResult<Map<String, String>>> readingList(
  GraphQLClient client,
) async {
  final result = await client.executeRaw(
    _readingList,
    operationName: 'ReadingList',
  );
  return result.mapData(
    (data) => {
      for (final entry in data.entries)
        if (entry.value case {'title': final String title}) entry.key: title,
    },
  );
}

Future<void> main() async {
  // Simulate two unavailable books in an otherwise successful HTTP response.
  final httpClient = MockClient(
    (_) async => http.Response(
      jsonEncode({
        'data': {
          'featured': {'title': 'A Small Planet'},
          'next': null,
          'archive': null,
        },
        'errors': [
          {
            'message': 'Temporarily unavailable',
            'path': ['next'],
          },
          {
            'message': 'Access denied',
            'path': ['archive'],
          },
        ],
        'extensions': {'requestId': 'demo-42'},
      }),
      200,
    ),
  );
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
  );

  try {
    final result = await readingList(client);
    if (result.isPartial) print('Some books are unavailable.');
    if (result.data case final books?) {
      for (final entry in books.entries) {
        print('${entry.key}: ${entry.value}');
      }
    }
    // Group once by response alias. Keep pathless errors at page level.
    final byPanel = result.errors.groupBy((error) => error.path?.firstOrNull);
    for (final group in byPanel.entries) {
      for (final error in group.value) {
        print('${group.key ?? 'page'}: ${error.message}');
      }
    }
    print('Request ${result.extensions?['requestId']}');
  } finally {
    client.close();
    httpClient.close();
  }
}
