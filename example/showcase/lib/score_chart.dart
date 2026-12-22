import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:plot_twist/plot_twist.dart';

/// Vote counts in AniList's ten score buckets, from 10 through 100.
class ScoreChart extends StatefulWidget {
  const ScoreChart({super.key, required this.counts});

  final List<int> counts;

  @override
  State<ScoreChart> createState() => _ScoreChartState();
}

class _ScoreChartState extends State<ScoreChart> {
  static const _scores = <double>[10, 20, 30, 40, 50, 60, 70, 80, 90, 100];
  static const _numbers = ChartLocaleData.symbols(group: ',');

  static Widget _label(BuildContext context, ChartTick tick) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(tick.label, maxLines: 1));

  List<double> get _votes => [
    for (final count in widget.counts) count.toDouble(),
  ];
  late final _data = ChartData.fromXY(_scores, _votes);

  @override
  void didUpdateWidget(ScoreChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.counts, widget.counts)) {
      _data.replaceAll(_scores, _votes);
    }
  }

  @override
  void dispose() {
    _data.dispose();
    super.dispose();
  }

  String _readout(int index) {
    final votes = widget.counts[index];
    final total = _numbers.formatNumber(votes.toDouble());
    return 'Score ${_scores[index].round()} · $total ${votes == 1 ? 'vote' : 'votes'}';
  }

  @override
  Widget build(BuildContext context) {
    assert(widget.counts.length == _scores.length);
    final peak = widget.counts.reduce(math.max);
    final ceiling = math.max(peak, 1) * 1.05;
    return Chart(
      semanticLabel: 'Votes by score',
      x: const LinearScale(
        range: FixedRange(5, 105),
        ticks: FixedTicks(_scores),
      ),
      y: LinearScale(
        range: FixedRange(0, ceiling),
        ticks: FixedTicks([for (var i = 1; i <= 4; i++) ceiling * i / 4]),
      ),
      bottom: const [
        ExcludeSemantics(
          child: ChartAxis(
            tickLength: 0,
            labelGap: 8,
            labelSpacing: 2,
            labelFit: ChartLabelFit.shorten(minWidth: 0),
            labelBuilder: _label,
            labelStyle: TextStyle(color: Color(0xFFA6A5B0), fontSize: 11),
            color: Color(0x28F7F7FA),
          ),
        ),
      ],
      children: [
        const ChartGrid(vertical: false, color: Color(0x14F7F7FA)),
        BarSeries(
          data: _data,
          color: const Color(0xFF8F80EF),
          colorOf: (_, _, votes) =>
              votes == peak ? const Color(0xFFD5FA5C) : null,
          cornerRadius: 4,
        ),
        for (final (index, score) in _scores.indexed)
          ChartPositioned.span(
            x1: .value(score - 5),
            x2: .value(score + 5),
            child: Semantics(
              container: true,
              label: _readout(index),
              child: const SizedBox.expand(),
            ),
          ),
        const ChartCrosshair(
          tap: true,
          showPoints: false,
          color: Color(0x55F7F7FA),
        ),
        ChartTooltip(
          builder: (context, hits) => DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF36353F),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                _readout(hits.first.index!),
                style: const TextStyle(
                  color: Color(0xFFF7F7FA),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
