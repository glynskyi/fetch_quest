import 'package:fetch_quest/fetch_quest.dart';
import 'package:ktx/ktx.dart';

import 'operations.g.dart';

/// Share the same HTTP deadline between the app and the live smoke test.
GraphQLClient createAniListClient() => GraphQLClient.http(
  Uri.https('graphql.anilist.co', '/'),
  requestTimeout: const Duration(seconds: 18),
);

enum Ranking { trending, popular, rated }

enum Medium { anime, manga }

final class const Snapshot({
  required final List<TitleInfo> titles,
  required final bool hasNext,
  required final String document,
  required final Map<String, Object?> variables,
  required final List<String> warnings,
  required final List<Activity> activities,
}) {
  // Count each union type after merging the two aliased activity lists.
  Map<String, int> get activityCounts =>
      activities.groupingBy((activity) => activity.kind).eachCount();
}

final class const TitleInfo({
  required final int id,
  required final String title,
  final String? cover,
  final String? banner,
  required final List<String> genres,
  final int? year,
  required final String format,
  final int? episodes,
  final int? chapters,
  final int? score,
  final int? popularity,
  required final List<int> counts,
  final String? synopsis,
  required final String url,
});

final class const Activity({
  final int? id,
  required final String kind,
  required final String label,
  final DateTime? time,
  required final int likes,
  required final int replies,
});

final class Catalog(final GraphQLClient _client) {
  Future<Snapshot> load({
    required Medium medium,
    required Ranking ranking,
    required int page,
    String? search,
  }) async {
    final term = search?.trim() ?? '';
    final operation = Discover(
      medium: switch (medium) {
        Medium.anime => MediaType.ANIME,
        Medium.manga => MediaType.MANGA,
      },
      sort: switch (ranking) {
        Ranking.trending => MediaSort.TRENDING_DESC,
        Ranking.popular => MediaSort.POPULARITY_DESC,
        Ranking.rated => MediaSort.SCORE_DESC,
      },
      page: page,
      search: term.isEmpty ? const Optional.absent() : Optional.value(term),
      withPulse: page == 1 && term.isEmpty,
    );
    final result = await _client.execute(operation);
    final warnings = result.errors.map((error) => error.message).toList();
    final data = result.data;
    final media = data?.catalog?.media?.nonNulls;
    if (data == null ||
        media == null ||
        (media.isEmpty && warnings.isNotEmpty)) {
      throw Exception(
        warnings.isEmpty ? 'AniList returned no catalog.' : warnings.join('\n'),
      );
    }

    // The global stream tends to contain only list updates. Sample recent
    // posts in the same request and merge a post returned by both aliases once.
    final seen = <int>{};
    final activities = [
      ...?data.pulse?.activities?.nonNulls.map(_update),
      ...?data.posts?.activities?.nonNulls.map(_post),
    ];
    return Snapshot(
      titles: List.unmodifiable(media.map((item) => _title(item, medium))),
      hasNext: data.catalog?.pageInfo?.hasNextPage ?? false,
      document: operation.document,
      variables: Map.unmodifiable(operation.variables),
      warnings: List.unmodifiable(warnings),
      activities: List.unmodifiable(
        activities.where((a) => a.id == null || seen.add(a.id!)),
      ),
    );
  }
}

TitleInfo _title(DiscoverDataCatalogMedia item, Medium medium) {
  // Scores are sparse and AniList does not guarantee their order.
  final buckets = item.stats?.scoreDistribution?.nonNulls.associateBy(
    (b) => b.score,
  );
  final names = item.title;
  return TitleInfo(
    id: item.id,
    title:
        names?.english ?? names?.romaji ?? names?.native ?? 'Title #${item.id}',
    cover: item.coverImage?.large,
    banner: item.bannerImage,
    genres: List.unmodifiable(item.genres?.nonNulls ?? const <String>[]),
    year: item.startDate?.year,
    format: switch (item.format) {
      MediaFormat.TV_SHORT => 'TV short',
      MediaFormat.MOVIE => 'Movie',
      MediaFormat.SPECIAL => 'Special',
      MediaFormat.MUSIC => 'Music',
      MediaFormat.MANGA => 'Manga',
      MediaFormat.NOVEL => 'Novel',
      MediaFormat.ONE_SHOT => 'One-shot',
      null => medium == Medium.anime ? 'Anime' : 'Manga',
      MediaFormatUnknown(:final value) => value.replaceAll('_', ' '),
      final format => format.value,
    },
    episodes: item.episodes,
    chapters: item.chapters,
    score: item.score,
    popularity: item.popularity,
    counts: List.unmodifiable([
      for (var score = 10; score <= 100; score += 10)
        buckets?[score]?.amount ?? 0,
    ]),
    synopsis: _plainText(item.synopsis),
    url: item.siteUrl ?? 'https://anilist.co/${medium.name}/${item.id}',
  );
}

String? _plainText(String? description) {
  // Even with asHtml: false, AniList can include breaks and emphasis tags.
  final text = description
      ?.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text == null || text.isEmpty ? null : text;
}

DateTime _time(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

Activity _update(DiscoverDataPulseActivities item) => switch (item) {
  DiscoverDataPulseActivitiesListActivity() => Activity(
    id: item.id,
    kind: item.gqlTypeName,
    label: switch (item.category) {
      ActivityType.ANIME_LIST => 'Anime update',
      ActivityType.MANGA_LIST => 'Manga update',
      _ => 'List update',
    },
    time: _time(item.createdAt),
    likes: item.likeCount,
    replies: item.replyCount,
  ),
  DiscoverDataPulseActivitiesTextActivity() => _postStats(
    item,
    item.gqlTypeName,
  ),
  DiscoverDataPulseActivitiesUnknown() ||
  DiscoverDataPulseActivitiesMessageActivity() => _other(item.gqlTypeName),
};

Activity _post(DiscoverDataPostsActivities item) => switch (item) {
  DiscoverDataPostsActivitiesTextActivity() => _postStats(
    item,
    item.gqlTypeName,
  ),
  DiscoverDataPostsActivitiesUnknown() ||
  DiscoverDataPostsActivitiesMessageActivity() ||
  DiscoverDataPostsActivitiesListActivity() => _other(item.gqlTypeName),
};

// Both TextActivity variants implement the same named fragment.
Activity _postStats(FragmentPostStats item, String kind) => Activity(
  id: item.id,
  kind: kind,
  label: 'Post',
  time: _time(item.createdAt),
  likes: item.likeCount,
  replies: item.replyCount,
);

Activity _other(String kind) =>
    Activity(kind: kind, label: 'Other activity', likes: 0, replies: 0);
