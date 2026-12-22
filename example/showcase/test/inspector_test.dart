import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/operations.fetch_quest.dart';
import 'package:framecast/inspector.dart';
import 'package:material_ui/material_ui.dart';

const _query =
    r'query Feed($page: Int!) { feed: Page(page: $page) { activities { __typename ...Item } } }';
const _fragment = 'fragment Item on TextActivity { text }';

Future<void> _open(
  WidgetTester tester,
  String document,
  Map<String, int> types, {
  Map<String, Object?> variables = const {'page': 3},
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        endDrawer: QueryInspector(
          document: document,
          variables: variables,
          types: types,
        ),
      ),
    ),
  );
  tester.state<ScaffoldState>(find.byType(Scaffold)).openEndDrawer();
  await tester.pumpAndSettle();
}

void main() {
  Finder ringAround(String total) => find
      .ancestor(of: find.text(total), matching: find.byType(CustomPaint))
      .first;

  testWidgets('shows variants and formats the selection and fragment', (
    tester,
  ) async {
    await _open(tester, '$_query $_fragment', {
      'TextActivity': 7,
      'ListActivity': 2,
    });
    expect(find.text('TextActivity  7'), findsOneWidget);
    expect(find.text('ListActivity  2'), findsOneWidget);
    expect(find.text('activities'), findsOneWidget);
    const gap = .05;
    expect(
      ringAround('9'),
      paints
        ..arc(sweepAngle: 14 * math.pi / 9 - gap)
        ..arc(sweepAngle: 4 * math.pi / 9 - gap),
    );
    final code = tester.widgetList<SelectableText>(find.byType(SelectableText));
    expect(code.first.textSpan!.toPlainText(), '{"page":3}');
    final query = code.last.textSpan!.toPlainText();
    expect(query, contains(r'feed: Page(page: $page)'));
    expect(query, contains('\n      __typename\n      ...Item'));
    expect(query, contains('\n\nfragment Item on TextActivity {\n  text\n}'));
    await tester.tap(find.byTooltip('Close inspector'));
    await tester.pumpAndSettle();
    expect(find.text('Query inspector'), findsNothing);
  });

  testWidgets('a single activity fills the ring on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _open(tester, _query, {'MessageActivity': 1});
    expect(find.text('MessageActivity  1'), findsOneWidget);
    expect(find.text('activity'), findsOneWidget);
    expect(ringAround('1'), paints..arc(sweepAngle: 2 * math.pi));
    await tester.ensureVisible(find.byTooltip('Copy query'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Copy query').hitTestable(), findsOneWidget);
  });

  testWidgets('an empty response shows a message without a chart', (
    tester,
  ) async {
    await _open(tester, _query, {});
    expect(find.text('No activities in this response.'), findsOneWidget);
    expect(find.text('activities'), findsNothing);
  });

  testWidgets('copies exact request data on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      },
    );
    const request = Discover(
      medium: MediaType.ANIME,
      sort: MediaSort.TRENDING_DESC,
      page: 2,
      withPulse: false,
    );
    await _open(tester, request.document, {}, variables: request.variables);
    expect(find.textContaining('withPulse is false'), findsOneWidget);
    expect(find.text('activities'), findsNothing);
    for (final (label, value) in [
      ('variables', jsonEncode(request.variables)),
      ('query', request.document),
    ]) {
      final button = find.byTooltip('Copy $label');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(copied, value);
      expect(find.byTooltip('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    }
  });
}
