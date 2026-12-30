import 'package:fetch_quest/cache.dart';
import 'package:fetch_quest/fetch_quest.dart';
import 'package:gql/language.dart' show parseString;
import 'package:gql_exec/gql_exec.dart' as gql;
import 'package:graphql/client.dart' show GraphQLCache;

import 'cache.g.dart';

// An existing screen uses a different operation, variable and field names.
final _existingQuery = gql.Request(
  operation: gql.Operation(
    operationName: 'BookDetails',
    document: parseString(r'''
      query BookDetails($key: ID!) {
        __typename
        book(id: $key) { __typename id title status }
      }
    '''),
  ),
  variables: const {'key': '42'},
);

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

    // The generated mutation requests the book's key and status, but no title.
    await client.executeCached(const PublishBook(id: '42'), cache: cache);
    final existing = store.readQuery(_existingQuery);
    final after = await client.executeCached(query, cache: cache);
    final book = after.dataOrThrow.book!;
    print('${book.label} is ${book.status.name}'); // Dune is PUBLISHED
    if (server.calls != 2 ||
        book.status != Status.PUBLISHED ||
        book.label != 'Dune' ||
        !deepEquals(existing, {
          '__typename': 'Query',
          'book': {
            '__typename': 'Book',
            'id': '42',
            'title': 'Dune',
            'status': 'PUBLISHED',
          },
        })) {
      throw StateError('Both screens should see the update after two calls.');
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
        '__typename': publish ? 'Mutation' : 'Query',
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
