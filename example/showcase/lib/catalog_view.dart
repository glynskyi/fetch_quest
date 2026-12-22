import 'dart:math' as math;

import 'package:ktx/collections.dart' show KtxNumIterable;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data/catalog.dart';
import 'pulse.dart';
import 'score_chart.dart';
import 'theme.dart';
import 'title_views.dart';

class CatalogView extends StatefulWidget {
  const CatalogView({
    super.key,
    required this.snapshot,
    required this.controller,
    required this.ranking,
    required this.medium,
    required this.search,
    required this.page,
    required this.onPage,
    required this.onRanking,
    required this.warning,
    required this.refresh,
  });

  final Snapshot snapshot;
  final ScrollController controller;
  final Ranking ranking;
  final Medium medium;
  final String? search;
  final int page;
  final ValueChanged<int> onPage;
  final ValueChanged<Ranking> onRanking;
  final String? warning;
  final VoidCallback? refresh;

  @override
  State<CatalogView> createState() => _CatalogViewState();
}

class _CatalogViewState extends State<CatalogView> {
  int _focus = 0;

  void _select(int index, {bool scroll = false}) {
    setState(() => _focus = index % widget.snapshot.titles.length);
    if (scroll && widget.controller.hasClients) {
      widget.controller.animateTo(
        0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  int rank(int index) => (widget.page - 1) * 12 + index + 1;

  @override
  Widget build(BuildContext context) {
    final titles = widget.snapshot.titles;
    final title = titles[_focus];
    final narrow = MediaQuery.sizeOf(context).width < 800;
    return SingleChildScrollView(
      controller: widget.controller,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        narrow ? 16 : 36,
        narrow ? 16 : 28,
        narrow ? 16 : 36,
        24,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1240),
          child: LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth;
              final stacked = width < 800;
              final cols = switch (width) {
                >= 1050 => 6,
                >= 700 => 4,
                >= 450 => 3,
                _ => 2,
              };
              final space = width < 600 ? 12.0 : 18.0;
              final posterWidth = (width - (cols - 1) * space) / cols;
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final height =
                  (width < 600 ? 298.0 : 332.0) +
                  math.max(0.0, scale - 1) * 100;
              final feature = Spotlight(
                title: title,
                rank: rank(_focus),
                ranking: widget.ranking,
                search: widget.search != null,
                next: titles.length == 1 ? null : () => _select(_focus + 1),
                previous: titles.length == 1 ? null : () => _select(_focus - 1),
              );
              final chart = _Ratings(title);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.warning case final warning?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        warning,
                        style: const TextStyle(color: Color(0xffffca84)),
                      ),
                    ),
                  if (stacked) ...[
                    SizedBox(height: height, child: feature),
                    const SizedBox(height: 14),
                    chart,
                  ] else
                    SizedBox(
                      height: height,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: feature),
                          const SizedBox(width: 20),
                          SizedBox(
                            width: math.max(314, width * .295),
                            child: chart,
                          ),
                        ],
                      ),
                    ),
                  SizedBox(height: narrow ? 20 : 32),
                  _SectionHeader(
                    heading: widget.search == null
                        ? 'Explore ${widget.medium.name}'
                        : 'Results for “${widget.search}”',
                    ranking: widget.ranking,
                    choose: widget.onRanking,
                    refresh: widget.refresh,
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: space,
                    runSpacing: 22,
                    children: [
                      for (final (index, item) in titles.indexed)
                        SizedBox(
                          width: posterWidth - .01,
                          child: Poster(
                            item: item,
                            selected: _focus == index,
                            select: () => _select(index, scroll: true),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.outlined(
                        tooltip: 'Previous page',
                        onPressed: widget.page == 1
                            ? null
                            : () => widget.onPage(widget.page - 1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Page ${widget.page}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton.outlined(
                        tooltip: 'Next page',
                        onPressed: widget.snapshot.hasNext
                            ? () => widget.onPage(widget.page + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  if (widget.snapshot.activities.isNotEmpty) ...[
                    const SizedBox(height: 34),
                    CommunityPulse(activities: widget.snapshot.activities),
                  ],
                  const SizedBox(height: 28),
                  const Divider(color: edge),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text(
                        'Built with Fetch Quest',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                      TextButton.icon(
                        onPressed: () => launchUrl(Uri.https('anilist.co')),
                        label: const Text('Data from AniList'),
                        icon: const Icon(Icons.arrow_outward_rounded, size: 16),
                        iconAlignment: IconAlignment.end,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.heading,
    required this.ranking,
    required this.choose,
    required this.refresh,
  });

  final String heading;
  final Ranking ranking;
  final ValueChanged<Ranking> choose;
  final VoidCallback? refresh;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final narrow = box.maxWidth < 720;
      final headingText = Text(
        heading,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          letterSpacing: -.65,
        ),
      );
      final refreshButton = IconButton(
        onPressed: refresh,
        icon: const Icon(Icons.refresh_rounded, size: 21, color: muted),
        tooltip: 'Refresh results',
      );
      final options = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, item) in Ranking.values.indexed) ...[
              if (index > 0) const SizedBox(width: 6),
              Semantics(
                selected: ranking == item,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: item == ranking ? background : muted,
                    backgroundColor: item == ranking ? primary : surface,
                    textStyle: const TextStyle(
                      fontFamily: 'Manrope',
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                    minimumSize: const Size(0, 38),
                    padding: EdgeInsets.symmetric(horizontal: narrow ? 11 : 16),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    if (ranking != item) choose(item);
                  },
                  icon: Icon(switch (item) {
                    Ranking.trending => Icons.trending_up_rounded,
                    Ranking.popular => Icons.local_fire_department_outlined,
                    Ranking.rated => Icons.star_outline_rounded,
                  }, size: 17),
                  label: Text(switch (item) {
                    Ranking.trending => 'Trending',
                    Ranking.popular => 'Popular',
                    Ranking.rated => 'Top rated',
                  }),
                ),
              ),
            ],
          ],
        ),
      );
      if (narrow) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: headingText),
                refreshButton,
              ],
            ),
            const SizedBox(height: 10),
            options,
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: headingText),
          options,
          const SizedBox(width: 10),
          refreshButton,
        ],
      );
    },
  );
}

class _Ratings extends StatelessWidget {
  const _Ratings(this.title);
  final TitleInfo title;

  @override
  Widget build(BuildContext context) {
    final votes = title.counts.sum;
    final compact = MediaQuery.sizeOf(context).width < 872;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: edge),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 17 : 22),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Audience score',
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                      letterSpacing: -.25,
                    ),
                  ),
                ),
                const Tooltip(
                  message: 'AniList weighted score and the number of votes in each score range.',
                  child: Icon(
                    Icons.info_outline_rounded,
                    color: muted,
                    size: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  title.score?.toString() ?? '–',
                  style: const TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.w800,
                    color: ink,
                    height: 1.18,
                    letterSpacing: -1.6,
                  ),
                ),
                const Text(
                  ' / 100',
                  style: TextStyle(
                    color: muted,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${number(votes)} votes',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: compact ? 128 : 156,
              child: votes == 0
                  ? const Center(
                      child: Text(
                        'No ratings yet',
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ScoreChart(counts: title.counts),
            ),
          ],
        ),
      ),
    );
  }
}
