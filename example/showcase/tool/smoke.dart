import 'dart:io';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:framecast/data/catalog.dart';

/// One live request. Run with `dart run tool/smoke.dart` from the showcase.
Future<void> main() async {
  final client = GraphQLClient.http(Uri.https('graphql.anilist.co'));
  try {
    final page = await Catalog(client)
        .load(medium: Medium.anime, ranking: Ranking.trending, page: 1)
        .timeout(const Duration(seconds: 20));
    if (page.warnings.isNotEmpty) throw StateError(page.warnings.join('\n'));
    final kinds = page.activities.map((item) => item.kind).toSet();
    final chart = page.titles.any((item) => item.counts.any((n) => n > 0));
    if (page.titles.length != 12 ||
        !chart ||
        !kinds.containsAll({'ListActivity', 'TextActivity'})) {
      throw StateError(
        'Expected 12 titles, score data, list updates and posts. '
        'Received ${page.titles.length} titles, chart=$chart, types=$kinds.',
      );
    }
    stdout.writeln(
      'AniList returned 12 titles, score data and ${kinds.join(' + ')}.',
    );
  } finally {
    client.close();
  }
}
