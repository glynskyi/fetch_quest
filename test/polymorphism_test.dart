import 'dart:convert';
import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/generator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/catalog.dart' show describe, label;
import '../example/catalog.g.dart';

void main() {
  test('catalog models and their injected operations match the source', () {
    final schema = File('example/catalog.graphqls').readAsStringSync();
    final source = generate(
      schema: schema,
      document: File('example/catalog.graphql').readAsStringSync(),
      unknownEnums: UnknownEnumPolicy.preserve,
    );
    expect(source, File('example/catalog.g.dart').readAsStringSync());
    for (final text in [
      const Search(details: false).document,
      const WatchCatalog().document,
    ]) {
      validate(schema: schema, document: text);
      expect('__typename'.allMatches(text), hasLength(1));
    }
  });

  test(
    'a subscription tolerates a future availability without losing the event',
    () {
      final event = const WatchCatalog().decode({
        'updated': {
          '__typename': 'Book',
          'id': '42',
          'title': 'Frankenstein',
          'availability': 'ON_HOLD',
        },
      });
      final item = event.updated as WatchCatalogDataUpdatedBook;
      expect(describe(item.availability), 'New status: ON_HOLD');
      expect(item.availability!.value, 'ON_HOLD');
      expect(describe(Availability.ON_SHELF), 'On shelf');
      expect(describe(null), 'No status');
    },
  );

  test('omitted fields and unknown types work in an exhaustive switch', () {
    final magazine = <String, Object?>{'__typename': 'Magazine', 'issue': 2};
    final result = const Search(details: false).decode({
      'search': [
        {'__typename': 'Book'},
        {'__typename': 'Author', 'name': 'Mary'},
        magazine,
      ],
    });
    expect(result.search.map(label), ['Book', 'Mary', 'New kind: Magazine']);
    final unknown = result.search.last as SearchDataSearchUnknown;
    magazine['issue'] = 3;
    expect(unknown.rawData['issue'], 2);
    expect(() => unknown.rawData.clear(), throwsUnsupportedError);
  });

  test('missing or malformed discriminators fail decoding', () {
    for (final invalid in [null, 1, '']) {
      expect(
        () => SearchDataSearch.fromJson({'__typename': invalid}),
        throwsFormatException,
      );
    }
    expect(() => SearchDataSearch.fromJson({}), throwsFormatException);
  });

  test('known and unknown events expose common interface fields', () async {
    final client = GraphQLClient.http(
      Uri.https('example.org', '/graphql'),
      subscriptionTransport: _Events(),
    );
    addTearDown(client.close);
    final events = await client.subscribe(const WatchCatalog()).toList();
    expect(events.map((e) => e.data!.updated.id), ['42', '43']);
    expect(events.first.data!.updated, isA<WatchCatalogDataUpdatedBook>());
    expect(events.last.data!.updated, isA<WatchCatalogDataUpdatedUnknown>());
    expect(events.last.data!.updated.gqlTypeName, 'Magazine');
  });

  test('unknown implementations validate common fields eagerly', () {
    expect(
      () => WatchCatalogDataUpdated.fromJson({'__typename': 'Magazine'}),
      throwsA(
        isA<ResponseDecodingException>()
            .having((e) => e.fieldPath, 'path', 'id')
            .having((e) => e.missing, 'missing', isTrue),
      ),
    );
  });

  for (final errorsFirst in [true, false]) {
    test(
      'partial list result preserves paths, errorsFirst=$errorsFirst',
      () async {
        final httpClient = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['operationName'], 'Search');
          expect(body['variables'], {'details': true});
          expect(body['query'], isNot(contains('WatchCatalog')));
          final errors = [
            {
              'message': 'Unpublished',
              'path': ['search', 0, 'title'],
            },
          ];
          return http.Response(
            jsonEncode({
              if (errorsFirst) 'errors': errors,
              'data': {
                'search': [
                  {'__typename': 'Book', 'title': null},
                  {'__typename': 'Author', 'name': 'Mary'},
                ],
              },
              if (!errorsFirst) 'errors': errors,
              'extensions': {'version': 3},
            }),
            200,
          );
        });
        addTearDown(httpClient.close);
        final client = GraphQLClient.http(
          Uri.https('example.org', '/graphql'),
          client: httpClient,
        );
        addTearDown(client.close);
        final result = await client.execute(const Search(details: true));
        expect(result.data!.search.map(label), ['Book', 'Mary']);
        expect(result.errors.single.path, ['search', 0, 'title']);
        expect(result.extensions, {'version': 3});
      },
    );
  }
}

final class _Events implements GraphQLSubscriptionTransport {
  @override
  Stream<Map<String, Object?>> subscribe(GraphQLRequest request) async* {
    expect(request.operationName, 'WatchCatalog');
    expect(request.document, isNot(contains('query Search')));
    for (final item in [
      {
        '__typename': 'Book',
        'id': '42',
        'title': 'Frankenstein',
        'availability': null,
      },
      {'__typename': 'Magazine', 'id': '43'},
    ]) {
      yield {
        'data': {'updated': item},
      };
    }
  }
}
