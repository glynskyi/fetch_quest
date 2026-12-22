import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data/catalog.dart';
import 'theme.dart';

String _meta(TitleInfo item) => [
  item.format,
  ?item.year,
  if (item.episodes case final episodes? when episodes > 1)
    '$episodes episodes',
  if (item.chapters case final chapters?) '$chapters chapters',
].join('   ·   ');

class Spotlight extends StatelessWidget {
  const Spotlight({
    super.key,
    required this.title,
    required this.rank,
    required this.ranking,
    required this.search,
    required this.previous,
    required this.next,
  });
  final TitleInfo title;
  final int rank;
  final Ranking ranking;
  final bool search;
  final VoidCallback? previous;
  final VoidCallback? next;

  @override
  Widget build(BuildContext context) {
    final category = search
        ? 'RESULT'
        : switch (ranking) {
            Ranking.trending => 'TRENDING',
            Ranking.popular => 'POPULAR',
            Ranking.rated => 'TOP RATED',
          };
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: LayoutBuilder(
        builder: (context, box) {
          final small = box.maxWidth < 545;
          return Stack(
            fit: StackFit.expand,
            children: [
              _Art(
                url: small
                    ? title.cover ?? title.banner
                    : title.banner ?? title.cover,
                fallback: small ? title.banner : title.cover,
                alignment: small ? const Alignment(0, -.55) : Alignment.center,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0x9806060b), Color(0x0806060b)],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0xfb0b0b13),
                      Color(0x940b0b13),
                      Color(0x000b0b13),
                    ],
                    stops: [0, .34, 1],
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(small ? 18 : 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: primary,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        '#$rank  $category',
                        style: const TextStyle(
                          color: background,
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                          height: 1.2,
                          letterSpacing: 1.25,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _meta(title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: Color(0xffe6e5ec),
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      title.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: small ? 28 : 38,
                        letterSpacing: small ? -.65 : -1.05,
                        height: 1.12,
                        color: Colors.white,
                      ),
                    ),
                    if (title.genres.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Text(
                        title.genres.take(4).join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: Color(0xffdfdfe5),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        FilledButton.icon(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (context) => _Details(title),
                          ),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            padding: EdgeInsets.symmetric(
                              horizontal: small ? 14 : 19,
                            ),
                            backgroundColor: ink,
                            foregroundColor: background,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                          ),
                          iconAlignment: IconAlignment.end,
                          label: const Text(
                            'View details',
                            maxLines: 1,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (previous != null) ...[
                          _Arrow(back: true, onTap: previous!),
                          const SizedBox(width: 8),
                          _Arrow(back: false, onTap: next!),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0x24ffffff)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.back, required this.onTap});
  final bool back;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onTap,
    tooltip: back ? 'Previous title' : 'Next title',
    style: IconButton.styleFrom(
      foregroundColor: Colors.white,
      backgroundColor: const Color(0x600f0e14),
      side: const BorderSide(color: Color(0x55ffffff)),
    ),
    icon: Icon(
      back ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
      size: 24,
    ),
  );
}

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.item,
    required this.selected,
    required this.select,
  });
  final TitleInfo item;
  final bool selected;
  final VoidCallback select;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      label: item.title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: select,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: .718,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _Art(url: item.cover),
                      if (item.score case final score?)
                        Positioned(
                          top: 10,
                          right: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xed17161b),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.star_rounded,
                                  color: primary,
                                  size: 16,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '$score',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: selected ? primary : const Color(0x18ffffff),
                            width: selected ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? primary : ink,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                [item.format, ?item.year].join('  ·  '),
                style: const TextStyle(color: muted, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Art extends StatelessWidget {
  const _Art({
    required this.url,
    this.fallback,
    this.alignment = Alignment.center,
  });
  final Alignment alignment;
  final String? url;
  final String? fallback;

  @override
  Widget build(BuildContext context) {
    const placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff3d3459), surface],
        ),
      ),
      child: Center(child: Icon(Icons.image_outlined, size: 32, color: muted)),
    );
    final path = url;
    if (path == null || !path.startsWith('https://')) return placeholder;
    return ColoredBox(
      color: surface,
      child: Image.network(
        path,
        fit: BoxFit.cover,
        alignment: alignment,
        excludeFromSemantics: true,
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        errorBuilder: (_, _, _) => fallback != null && fallback != path
            ? _Art(url: fallback)
            : placeholder,
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details(this.item);
  final TitleInfo item;

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    backgroundColor: surface,
    insetPadding: const EdgeInsets.all(16),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 190,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _Art(url: item.banner ?? item.cover, fallback: item.cover),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: background,
                        foregroundColor: ink,
                      ),
                      tooltip: 'Close details',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _meta(item),
                    style: const TextStyle(
                      color: violet,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 26,
                      height: 1.2,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (item.genres.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        item.genres.join('  ·  '),
                        style: const TextStyle(color: muted),
                      ),
                    ),
                  const SizedBox(height: 18),
                  SelectableText(
                    item.synopsis ?? 'No synopsis available.',
                    style: const TextStyle(
                      fontSize: 15,
                      color: ink,
                      height: 1.55,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 18,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        label: const Text('Open on AniList'),
                        icon: const Icon(Icons.open_in_new_rounded, size: 17),
                        onPressed: () async {
                          final uri = Uri.tryParse(item.url);
                          final ok =
                              uri != null &&
                              uri.scheme == 'https' &&
                              uri.host == 'anilist.co' &&
                              await launchUrl(uri);
                          if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Unable to open AniList.'),
                              ),
                            );
                          }
                        },
                      ),
                      if (item.popularity case final users?)
                        Text(
                          '${number(users)} members',
                          style: const TextStyle(color: muted),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
