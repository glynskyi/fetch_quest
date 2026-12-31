import 'package:fetch_quest/fetch_quest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/catalog.dart';

import 'fixtures.dart';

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
              {...mediaDefaults(), 'id': 42},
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
      final response = await Catalog(GraphQLClient(transport)).load(
        medium: Medium.anime,
        ranking: Ranking.trending,
        page: 1,
        search: '  ',
      );
      expect(response.errors, isEmpty);
      expect(response.isPartial, isFalse);
      final result = response.data!;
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
        {
          'message': 'Banner unavailable',
          'path': ['catalog', 'media', 1, 'bannerImage'],
          'extensions': {'code': 'MISSING_ART'},
        },
        {
          'message': 'Cover unavailable',
          'path': ['catalog', 'media', 1, 'coverImage'],
        },
      ],
      'extensions': {'requestId': 'test-42'},
      'data': {
        'catalog': {
          'pageInfo': null,
          'media': [
            null,
            {
              ...mediaDefaults(),
              'id': 7,
              'title': {'native': null, 'english': null, 'romaji': 'On Air'},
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
    final response = await Catalog(GraphQLClient(transport)).load(
      medium: Medium.manga,
      ranking: Ranking.rated,
      page: 1,
      search: '  air ',
    );
    expect(response.isPartial, isTrue);
    expect(response.extensions, {'requestId': 'test-42'});
    expect(response.errors.map((e) => e.message), [
      'Banner unavailable',
      'Cover unavailable',
    ]);
    expect(response.errors.first.path, ['catalog', 'media', 1, 'bannerImage']);
    expect(response.errors.first.extensions, {'code': 'MISSING_ART'});
    expect(response.errors.last.path, ['catalog', 'media', 1, 'coverImage']);
    final result = response.data!;
    expect(result.variables, {
      'medium': 'MANGA',
      'sort': 'SCORE_DESC',
      'page': 1,
      'search': 'air',
      'withPulse': false,
    });
    expect(result.activities, isEmpty);
    expect(result.activityCounts, isEmpty);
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
              'pageInfo': null,
              'media': [
                {...mediaDefaults(), 'id': 42, 'format': 'INTERACTIVE_SERIES'},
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
    expect(page.data!.titles.single.format, 'INTERACTIVE SERIES');
  });

  test('empty later pages omit pulse and are valid results', () async {
    final transport = _Transport({
      'data': {
        'catalog': {'pageInfo': null, 'media': []},
      },
    });
    final response = await Catalog(GraphQLClient(transport))
        .load(medium: Medium.anime, ranking: Ranking.popular, page: 2);
    final result = response.data!;
    expect(result.titles, isEmpty);
    expect(result.hasNext, isFalse);
    expect(result.variables['withPulse'], isFalse);
    expect(result.variables['sort'], 'POPULARITY_DESC');
  });

  test('keeps errors and extensions when data is null', () async {
    final transport = _Transport({
      'data': null,
      'errors': [
        {
          'message': 'Catalog unavailable',
          'path': ['catalog'],
        },
      ],
      'extensions': {'requestId': 'test-43'},
    });
    final result = await Catalog(GraphQLClient(transport))
        .load(medium: Medium.anime, ranking: Ranking.trending, page: 1);
    expect(result.data, isNull);
    expect(result.isPartial, isFalse);
    expect(result.errors.single.message, 'Catalog unavailable');
    expect(result.errors.single.path, ['catalog']);
    expect(result.extensions, {'requestId': 'test-43'});
  });
}
