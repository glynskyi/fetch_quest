import 'package:fetch_quest/fetch_quest.dart';

import 'catalog.g.dart';

String label(SearchDataSearch item) => switch (item) {
  SearchDataSearchBook(:final title) => title ?? 'Book',
  SearchDataSearchAuthor(:final name) => name,
  SearchDataSearchUnknown(:final gqlTypeName) => 'New kind: $gqlTypeName',
};

Future<void> main() async {
  final catalog = _LocalCatalog();
  final client = GraphQLClient(catalog, subscriptionTransport: catalog);
  try {
    final results = await client.execute(const Search(details: false));
    for (final item in results.data!.search) {
      print(label(item));
    }

    await for (final event in client.subscribe(const WatchCatalog())) {
      if (event.data?.updated case final item?) {
        print('Updated ${item.gqlTypeName} #${item.id}');
      }
    }
  } finally {
    client.close();
  }
}

// A fixed data source keeps this example runnable without a server.
final class _LocalCatalog
    implements GraphQLTransport, GraphQLSubscriptionTransport {
  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async => {
    'data': {
      'search': [
        {
          '__typename': 'Book',
          if (request.variables['details'] == true) 'title': 'Frankenstein',
        },
        {'__typename': 'Author', 'name': 'Mary Shelley'},
        {'__typename': 'Magazine'},
      ],
    },
  };

  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) async* {
    yield {
      'data': {
        'updated': {'__typename': 'Book', 'id': '42', 'title': 'Frankenstein'},
      },
    };
  }
}
