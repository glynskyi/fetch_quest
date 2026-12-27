import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../example/patch/update.g.dart';

void main() {
  test(
    'a nullable patch can omit, clear or update in the same mutation',
    () async {
      const update = UpdateShows(
        shows: [
          ShowPatch(id: 'a'),
          ShowPatch(id: 'b', capacity: Optional.value(null)),
          ShowPatch(id: 'c', capacity: Optional.value('120')),
        ],
      );
      final wire = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expect(body['variables'], {
          'shows': [
            {'id': 'a'},
            {'id': 'b', 'capacity': null},
            {'id': 'c', 'capacity': 120},
          ],
        });
        return http.Response(
          '{"data":{"updateShows":[{"id":"c","capacity":120}]}}',
          200,
        );
      });
      final client = GraphQLClient.http(
        Uri.https('example.test', '/graphql'),
        client: wire,
      );
      addTearDown(wire.close);
      addTearDown(client.close);
      final data = (await client.execute(update)).dataOrThrow;
      expect(data.updateShows.single.capacity, '120');
    },
  );

  test('the same client sends only the corrected batch', () async {
    const patch = ShowPatch(
      id: 'private-id',
      capacity: Optional.value('private-text'),
    );
    const update = UpdateShows(
      shows: [
        ShowPatch(id: 'a'),
        patch,
      ],
    );
    Matcher failure(String path) => isA<ScalarEncodingException>()
        .having((e) => e.scalar, 'scalar', 'SeatCount')
        .having((e) => e.path, 'path', path)
        .having((e) => e.cause, 'null result', isNull)
        .having(
          (e) => e.toString(),
          'safe diagnostic',
          isNot(contains('private')),
        );
    expect(patch.toJson, throwsA(failure('ShowPatch.capacity')));
    final posts = <http.Request>[];
    final wire = MockClient((request) async {
      posts.add(request);
      return http.Response(
        '{"data":{"updateShows":[{"id":"a","capacity":null},'
        '{"id":"private-id","capacity":80}]}}',
        200,
      );
    });
    final client = GraphQLClient.http(
      Uri.https('example.test', '/graphql'),
      client: wire,
    );
    addTearDown(wire.close);
    addTearDown(client.close);
    await expectLater(
      client.execute(update),
      throwsA(
        isA<GraphQLProtocolException>()
            .having(
              (e) => e.requestStage,
              'request stage',
              GraphQLRequestStage.beforeSend,
            )
            .having(
              (e) => e.cause,
              'cause',
              failure(r'UpdateShows.$shows[1].capacity'),
            ),
      ),
    );
    expect(posts, isEmpty);

    const corrected = UpdateShows(
      shows: [
        ShowPatch(id: 'a'),
        ShowPatch(id: 'private-id', capacity: Optional.value('80')),
      ],
    );
    final result = (await client.execute(corrected)).dataOrThrow;
    expect(posts, hasLength(1));
    expect(posts.single.method, 'POST');
    final body = jsonDecode(posts.single.body) as Map<String, Object?>;
    expect(body['variables'], {
      'shows': [
        {'id': 'a'},
        {'id': 'private-id', 'capacity': 80},
      ],
    });
    expect(result.updateShows.last.id, 'private-id');
    expect(result.updateShows.last.capacity, '80');
  });

  test('a codec error remains available without appearing in diagnostics', () {
    final original = ArgumentError.value('private-text');
    final failure = ScalarEncodingException(
      scalar: 'SeatCount',
      path: r'UpdateShows.$shows[1].capacity',
      cause: original,
    );
    expect(failure, isA<FormatException>());
    expect(failure.cause, same(original));
    expect(failure.source, isNull);
    expect(failure.toString(), isNot(contains('private-text')));
    expect(failure.message, contains(failure.path));
  });
}
