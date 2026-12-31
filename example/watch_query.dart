import 'dart:async';

import 'package:fetch_quest/fetch_quest.dart';

import 'books.g.dart';

// The notification carries no book data. Read the current title each time.
final class _Books implements GraphQLTransport {
  String title = 'First edition';

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async => {
    'data': {
      'book': {
        'id': request.variables['id'],
        'label': title,
        'revision': null,
        'subtitle': null,
        'status': 'PUBLISHED',
        'authors': <Object?>[],
      },
    },
  };
}

Future<void> main() async {
  final books = _Books();
  final client = GraphQLClient(books);
  final changes = StreamController<void>();
  try {
    final snapshots = client
        .watchQuery(const GetBook(id: '42'), refreshOn: changes.stream)
        // Skip a refresh that returns the same contents.
        .distinct();
    // Start listening before the first notification arrives.
    final done = snapshots.forEach((result) {
      print(result.dataOrThrow.book?.label);
    });
    changes.add(null);
    await Future<void>.delayed(Duration.zero);
    books.title = 'Second edition';
    changes.add(null);
    await changes.close();
    await done;
  } finally {
    client.close();
  }
}
