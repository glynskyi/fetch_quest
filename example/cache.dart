import 'package:fetch_quest/cache.dart';
import 'package:fetch_quest/fetch_quest.dart';
import 'package:graphql/client.dart' show GraphQLCache;

import 'cache.g.dart';

Future<void> main() async {
  final store = GraphQLCache();
  final cache = GraphQLCacheAdapter(
    read: store.readQuery,
    write: store.writeQuery,
  );
  final server = _BookServer();
  final client = GraphQLClient(server);
  try {
    const query = CachedBook(id: '42');
    final before = await client.executeCached(query, cache: cache);
    print(before.dataOrThrow.book!.status.name); // DRAFT

    // The mutation returns only the fields needed to update the same Book.
    await client.executeCached(const PublishBook(id: '42'), cache: cache);
    final after = await client.executeCached(query, cache: cache);
    final book = after.dataOrThrow.book!;
    print('${book.label} is ${book.status.name}'); // Dune is PUBLISHED
    if (server.calls != 2 || book.status != Status.PUBLISHED) {
      throw StateError('Expected the updated book without a third request.');
    }
  } finally {
    client.close();
  }
}

final class _BookServer implements GraphQLTransport {
  int calls = 0;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    calls++;
    final publish = request.operationName == 'PublishBook';
    return {
      'data': {
        (publish ? 'editBook' : 'book'): {
          '__typename': 'Book',
          'id': request.variables['id'],
          if (!publish) 'label': 'Dune',
          'status': publish ? 'PUBLISHED' : 'DRAFT',
        },
      },
    };
  }
}
