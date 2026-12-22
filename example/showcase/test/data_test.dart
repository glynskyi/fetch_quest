import 'package:fetch_quest/fetch_quest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/catalog.dart';

final class _Transport(final Map<String, Object?> response)
    implements GraphQLTransport {
  late final GraphQLRequest request;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    this.request = request;
    return response;
  }
}

void main() {
  test(
    'sends the displayed operation and decodes public activity metadata',
    () async {
      final transport = _Transport({
        'data': {
          'catalog': {
            'pageInfo': {'hasNextPage': true},
            'media': [
              {'id': 42},
            ],
          },
          'pulse': {
            'activities': [
              null,
              {
                '__typename': 'ListActivity',
                'id': 90,
                'category': 'MANGA_LIST',
                'createdAt': 30,
                'likeCount': 3,
                'replyCount': 2,
              },
              {'__typename': 'FutureActivity'},
              {
                '__typename': 'TextActivity',
                'id': 81,
                'createdAt': 25,
                'likeCount': 5,
                'replyCount': 1,
              },
            ],
          },
          'posts': {
            'activities': [
              {
                '__typename': 'TextActivity',
                'id': 81,
                'createdAt': 25,
                'likeCount': 5,
                'replyCount': 1,
              },
            ],
          },
        },
      });
      final result = await Catalog(GraphQLClient(transport)).load(
        medium: Medium.anime,
        ranking: Ranking.trending,
        page: 1,
        search: '  ',
      );
      expect(transport.request.operationName, 'Discover');
      expect(result.document, transport.request.document);
      expect(result.document, contains('isAdult: false'));
      expect(result.document, contains('__typename'));
      expect(result.variables, transport.request.variables);
      expect(result.variables, {
        'medium': 'ANIME',
        'sort': 'TRENDING_DESC',
        'page': 1,
        'withPulse': true,
      });
      expect(result.hasNext, isTrue);
      expect(result.titles.single.counts, List.filled(10, 0));
      expect(result.activities.map((item) => item.label), [
        'Manga update',
        'Other activity',
        'Post',
      ]);
      expect(result.activities.first.time, DateTime.utc(1970, 1, 1, 0, 0, 30));
      expect(result.activities.first.likes, 3);
      expect(result.activities[1].kind, 'FutureActivity');
      expect(result.activities[1].time, isNull);
      expect(result.activities.where((item) => item.id == 81), hasLength(1));
      expect(result.activityCounts, {
        'ListActivity': 1,
        'FutureActivity': 1,
        'TextActivity': 1,
      });
      expect(result.activities.last.replies, 1);
    },
  );

  test('retains partial results and maps sparse scores by bucket', () async {
    final transport = _Transport({
      'errors': [
        {'message': 'Banner unavailable'},
      ],
      'data': {
        'catalog': {
          'media': [
            null,
            {
              'id': 7,
              'title': {'romaji': 'On Air'},
              'genres': [null, 'Drama'],
              'synopsis': '<b>Hello</b><br>Lights &amp; cameras.',
              'stats': {
                'scoreDistribution': [
                  {'score': 100, 'amount': 10},
                  null,
                  {'score': 10, 'amount': 1},
                  {'score': 20, 'amount': null},
                ],
              },
            },
          ],
        },
      },
    });
    final result = await Catalog(GraphQLClient(transport)).load(
      medium: Medium.manga,
      ranking: Ranking.rated,
      page: 1,
      search: '  air ',
    );
    expect(result.variables, {
      'medium': 'MANGA',
      'sort': 'SCORE_DESC',
      'page': 1,
      'search': 'air',
      'withPulse': false,
    });
    expect(result.activities, isEmpty);
    expect(result.activityCounts, isEmpty);
    expect(result.warnings, ['Banner unavailable']);
    final item = result.titles.single;
    expect(item.title, 'On Air');
    expect(item.genres, ['Drama']);
    expect(item.synopsis, 'Hello Lights & cameras.');
    expect(item.url, 'https://anilist.co/manga/7');
    expect(item.counts, [1, 0, 0, 0, 0, 0, 0, 0, 0, 10]);
    expect(() => item.counts.clear(), throwsUnsupportedError);
  });

  test('a server-side format addition does not hide a title', () async {
    final catalog = Catalog(
      GraphQLClient(
        _Transport({
          'data': {
            'catalog': {
              'media': [
                {'id': 42, 'format': 'INTERACTIVE_SERIES'},
              ],
            },
          },
        }),
      ),
    );
    final page = await catalog.load(
      medium: Medium.anime,
      ranking: Ranking.trending,
      page: 1,
    );
    expect(page.titles.single.format, 'INTERACTIVE SERIES');
  });

  test('empty later pages omit pulse and are valid results', () async {
    final transport = _Transport({
      'data': {
        'catalog': {'media': []},
      },
    });
    final result = await Catalog(GraphQLClient(transport))
        .load(medium: Medium.anime, ranking: Ranking.popular, page: 2);
    expect(result.titles, isEmpty);
    expect(result.hasNext, isFalse);
    expect(result.variables['withPulse'], isFalse);
    expect(result.variables['sort'], 'POPULARITY_DESC');
  });

  test('reports GraphQL failure when no catalog can be shown', () async {
    final transport = _Transport({
      'data': null,
      'errors': [
        {'message': 'Catalog unavailable'},
      ],
    });
    await expectLater(
      Catalog(GraphQLClient(transport))
          .load(medium: Medium.anime, ranking: Ranking.trending, page: 1),
      throwsA(
        predicate((error) => error.toString().contains('Catalog unavailable')),
      ),
    );
  });
}
