import 'package:fetch_quest/fetch_quest.dart';
import 'package:test/test.dart';

import '../example/adapter.dart' show OfflineLink;
import '../example/catalog.g.dart';

void main() {
  const watch = WatchCatalog();
  const payload = {
    'data': {
      'updated': {'__typename': 'Author', 'id': '42', 'name': 'Mary Shelley'},
    },
    'errors': null,
  };
  late OfflineLink link;
  late GraphQLClient client;

  setUp(() {
    link = OfflineLink();
    client = GraphQLClient.http(
      Uri.https('books.example', '/graphql'),
      subscriptionTransport: GraphQLSubscriptionTransport.fromCallback(
        link.subscribe,
      ),
    );
    addTearDown(client.close);
  });

  test('only a successful repeat send refreshes that listener', () async {
    final refreshes = <String>[];
    final shelf = client
        .subscribe(watch, onResubscribe: () => refreshes.add('shelf'))
        .listen((_) => fail('The shelf should stay quiet.'));
    final search = client
        .subscribe(watch, onResubscribe: () => refreshes.add('search'))
        .toList();
    final [first, second] = link.active;
    first.connected(writable: false);
    first.connected();
    second.connected();
    first.connected(writable: false);
    expect(refreshes, isEmpty);
    final request = {
      'query': watch.document,
      'operationName': watch.operationName,
      'variables': watch.variables,
    };
    expect(first.outgoing, [request]);
    expect(second.outgoing, [request]);

    first.connected();
    expect(first.outgoing, [request, request]);
    expect(refreshes, ['shelf']);
    await shelf.cancel();
    expect(link.active, [second]);
    first.connected();
    expect(first.outgoing, hasLength(2));
    expect(refreshes, ['shelf']);

    second.connected();
    second.events.add(payload);
    await second.events.close();
    final author = (await search).single.dataOrThrow.updated;
    expect(author, isA<WatchCatalogDataUpdatedAuthor>());
    expect((author as WatchCatalogDataUpdatedAuthor).name, 'Mary Shelley');
    expect(refreshes, ['shelf', 'search']);
    expect(link.active, isEmpty);
  });

  test('preserves partial data and rejects malformed error lists', () async {
    final results = client.subscribe(watch).toList();
    final connection = link.active.single;
    connection.connected();
    connection.events.add({
      ...payload,
      'errors': [
        {'message': 'Partial'},
      ],
    });
    await connection.events.close();
    final result = (await results).single;
    expect(result.data?.updated.id, '42');
    expect(result.errors.single.message, 'Partial');

    final failure = expectLater(
      client.subscribe(watch),
      emitsInOrder([emitsError(isA<GraphQLProtocolException>()), emitsDone]),
    );
    final invalid = link.active.single;
    invalid.connected();
    invalid.events.add({...payload, 'errors': []});
    await failure;
    expect(link.active, isEmpty);
  });
}
