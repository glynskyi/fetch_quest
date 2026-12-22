import 'package:material_ui/material_ui.dart';

import 'data/catalog.dart';
import 'theme.dart';

class CommunityPulse extends StatelessWidget {
  const CommunityPulse({super.key, required this.activities});

  final List<Activity> activities;

  @override
  Widget build(BuildContext context) {
    if (activities.isEmpty) return const SizedBox.shrink();

    // Merge the two independently sorted AniList pages, keeping unknowns last.
    final recent = activities.toList()
      ..sort(
        (a, b) => (b.time?.millisecondsSinceEpoch ?? -1).compareTo(
          a.time?.millisecondsSinceEpoch ?? -1,
        ),
      );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >=
            50 * MediaQuery.textScalerOf(context).scale(13);
        return DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'Manrope',
            color: muted,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Wrap(
                spacing: 16,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Community pulse',
                    style: TextStyle(
                      color: ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.7,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.account_tree_outlined, color: muted, size: 15),
                      SizedBox(width: 6),
                      Text('ActivityUnion', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ],
              ),
              SizedBox(height: wide ? 20 : 12),
              if (wide)
                Table(
                  columnWidths: const {
                    0: FlexColumnWidth(3),
                    1: FlexColumnWidth(2.5),
                    2: FlexColumnWidth(2),
                    3: FlexColumnWidth(1.5),
                    4: FlexColumnWidth(1.5),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  border: const TableBorder(
                    horizontalInside: BorderSide(color: edge),
                  ),
                  children: [
                    const TableRow(
                      children: [
                        Text('Activity'),
                        Text('GraphQL type'),
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: Text('Local time'),
                        ),
                        Text('Likes', textAlign: TextAlign.end),
                        Text('Replies', textAlign: TextAlign.end),
                      ],
                    ),
                    for (final item in recent)
                      TableRow(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: _label(item),
                          ),
                          _kind(item),
                          _time(item),
                          _count(item.likes, item.time != null, 'likes'),
                          _count(item.replies, item.time != null, 'replies'),
                        ],
                      ),
                  ],
                )
              else
                for (final item in recent) ...[
                  const Divider(height: 1, color: edge),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [_label(item), _time(item)],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _kind(item),
                            if (item.time != null)
                              Wrap(
                                spacing: 18,
                                children: [
                                  _metric(
                                    Icons.favorite_border_rounded,
                                    item.likes,
                                    'likes',
                                  ),
                                  _metric(
                                    Icons.chat_bubble_outline_rounded,
                                    item.replies,
                                    'replies',
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  Color _accent(Activity item) => switch (item.kind) {
    'ListActivity' => primary,
    'TextActivity' => violet,
    _ => muted,
  };

  Widget _label(Activity item) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        switch (item.label) {
          'Anime update' => Icons.play_circle_outline_rounded,
          'Manga update' => Icons.menu_book_rounded,
          'List update' => Icons.list_alt_rounded,
          'Post' => Icons.notes_rounded,
          _ => Icons.more_horiz_rounded,
        },
        color: _accent(item),
        size: 19,
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          item.label,
          style: const TextStyle(
            color: ink,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );

  Widget _kind(Activity item) =>
      Text(item.kind, style: TextStyle(color: _accent(item), fontSize: 12));

  Widget _time(Activity item) {
    final local = item.time?.toLocal();
    if (local == null) return const Text('—');
    final clock = local.toIso8601String().substring(11, 19);
    return Tooltip(
      message: local.toString().split('.').first,
      child: Text(clock, semanticsLabel: '$clock local time'),
    );
  }

  Widget _metric(IconData icon, int value, String name) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: muted),
      const SizedBox(width: 5),
      Flexible(child: _count(value, true, name)),
    ],
  );

  Widget _count(int value, bool available, String name) => Text(
    available ? number(value) : '—',
    semanticsLabel: available ? '$value $name' : '$name unavailable',
    textAlign: TextAlign.end,
  );
}
