import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/migration.dart' show Books, publishMessage;

typedef Json = Map<String, Object?>;

GraphQLClient mockClient(http.Response Function(Json body) respond) {
  final httpClient = MockClient(
    (request) async => respond(jsonDecode(request.body) as Json),
  );
  addTearDown(httpClient.close);
  final client = GraphQLClient.http(
    Uri.https('books.example', '/graphql'),
    client: httpClient,
  );
  addTearDown(client.close);
  return client;
}

const book = {
  'id': '42',
  'revision': null,
  'label': 'A Small Planet',
  'subtitle': null,
  'status': 'PUBLISHED',
};

http.Response partial(String field) => http.Response(
  jsonEncode({
    'data': {
      field: {...book, if (field == 'book') 'authors': <Object>[]},
    },
    'errors': [
      {
        'message': 'Subtitle unavailable',
        'path': [field, 'subtitle'],
      },
    ],
    'extensions': {'requestId': 'demo'},
  }),
  200,
);

void main() {
  test('only reads move while the old publisher is installed', () async {
    final requests = <Json>[];
    final edits = <(String, bool)>[];
    final client = mockClient((body) {
      requests.add(body);
      return partial('book');
    });
    final books = Books(
      client,
      legacyPublish: (id, {required clearSubtitle}) async {
        edits.add((id, clearSubtitle));
        return false;
      },
    );

    final preview = await books.previewTitle('42');
    expect(preview.data, 'A Small Planet');
    expect(preview.isPartial, isTrue);
    expect(preview.errors.single.path, ['book', 'subtitle']);
    expect(preview.extensions?['requestId'], 'demo');
    expect(preview.statusCode, 200);

    expect(await books.publish('42', clearSubtitle: true), isFalse);
    expect(edits, [('42', true)]);
    expect(requests.single['operationName'], 'GetBook');
    expect(requests.single['variables'], {'id': '42'});
  });

  test('the migrated edit distinguishes omission from explicit null', () async {
    for (final clear in [false, true]) {
      final requests = <Json>[];
      final client = mockClient((body) {
        requests.add(body);
        return http.Response(
          jsonEncode({
            'data': {'editBook': book},
          }),
          200,
        );
      });

      expect(await Books(client).publish('42', clearSubtitle: clear), isTrue);
      expect(requests.single['operationName'], 'EditBook');
      expect(requests.single['variables'], {
        'id': '42',
        'patch': {'status': 'PUBLISHED', if (clear) 'subtitle': null},
      });
    }
  });

  for (final (reason, respond) in [
    ('GraphQL error', () => partial('editBook')),
    ('Missing data', () => http.Response('{"data":null}', 200)),
    ('Request failed', () => throw http.ClientException('Lost reply')),
    ('Invalid request or reply', () => http.Response('{"data":', 200)),
  ]) {
    test('$reason leaves the edit unconfirmed without retrying', () async {
      var sends = 0;
      final books = Books(
        mockClient((_) {
          sends++;
          return respond();
        }),
      );

      final message = await publishMessage(books, '42', clearSubtitle: true);
      expect(message, '$reason. Check book 42 before retrying.');
      expect(sends, 1);
    });
  }
}
