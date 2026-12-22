import 'dart:io';

import 'package:framecast/data/catalog.dart';
import 'package:ktx/collections.dart' show KtxNumIterable;

/// One live request. Run with `dart run tool/smoke.dart` from the showcase.
Future<void> main() async {
  final client = createAniListClient();
  try {
    final result = await Catalog(client)
        .load(medium: Medium.anime, ranking: Ranking.trending, page: 1);
    if (result.errors.isNotEmpty) {
      throw StateError(result.errors.map((error) => error.message).join('\n'));
    }
    final page = result.data;
    if (page == null) throw StateError('AniList returned no catalog.');
    final counts = page.activityCounts;
    final chart = page.titles.any((item) => item.counts.any((n) => n > 0));
    if (page.titles.length != 12 ||
        !chart ||
        !counts.containsKey('ListActivity') ||
        !counts.containsKey('TextActivity') ||
        counts.values.sum != page.activities.length) {
      throw StateError(
        'Expected 12 titles, score data, list updates and posts. '
        'Received ${page.titles.length} titles, chart=$chart, types=$counts.',
      );
    }
    stdout.writeln(
      'AniList returned 12 titles, score data and activity counts $counts.',
    );
  } finally {
    client.close();
  }
}
