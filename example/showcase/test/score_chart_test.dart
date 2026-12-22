import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/score_chart.dart';

void main() {
  const counts = [0, 1, 2, 5, 15, 50, 100, 2500, 500, 300];

  Widget chart(List<int> votes) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(
      child: SizedBox(
        width: 270,
        height: 156,
        child: ScoreChart(counts: votes),
      ),
    ),
  );

  testWidgets('exposes score buckets and updates counts on a pinned tap', (
    tester,
  ) async {
    await tester.pumpWidget(chart(counts));
    final left = tester.getTopLeft(find.byType(ScoreChart)).dx;
    for (var score = 10; score <= 100; score += 10) {
      final center = tester.getCenter(find.text('$score'));
      expect(center.dx - left, closeTo((score - 5) * 2.7, 0.1));
    }
    expect(find.bySemanticsLabel('Score 20 · 1 vote'), findsOneWidget);
    expect(find.bySemanticsLabel('Score 80 · 2,500 votes'), findsOneWidget);

    final target = tester.getCenter(find.text('80')) - const Offset(0, 50);
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(find.text('Score 80 · 2,500 votes'), findsOneWidget);

    await tester.pumpWidget(chart(List.filled(10, 0)));
    await tester.pumpAndSettle();
    expect(find.text('Score 80 · 0 votes'), findsOneWidget);
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    expect(find.text('Score 80 · 0 votes'), findsNothing);
  });

  testWidgets('follows hover across the chart and clears on exit', (
    tester,
  ) async {
    await tester.pumpWidget(chart(counts));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    final origin = tester.getTopLeft(find.byType(ScoreChart));
    await mouse.moveTo(origin + const Offset(12, 30));
    await tester.pumpAndSettle();
    expect(find.text('Score 10 · 0 votes'), findsOneWidget);
    await mouse.moveTo(origin + const Offset(258, 30));
    await tester.pumpAndSettle();
    expect(find.text('Score 100 · 300 votes'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('Score 100 · 300 votes'), findsNothing);
  });
}
