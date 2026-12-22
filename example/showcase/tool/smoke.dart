import 'dart:io';

import 'package:framecast/data/catalog.dart';
import 'package:ktx/collections.dart' show KtxNumIterable;

/// One live request. Run with `dart run tool/smoke.dart` from the showcase.
Future<void> main() async {
  final client = createAniListClient();
  try {
    final page = await Catalog(client)
        .load(medium: Medium.anime, ranking: Ranking.trending, page: 1);
    if (page.warnings.isNotEmpty) throw StateError(page.warnings.join('\n'));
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
