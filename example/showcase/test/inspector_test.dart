import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/operations.g.dart';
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
  testWidgets('shows variants and formats the selection and fragment', (
    tester,
  ) async {
    await _open(tester, '$_query $_fragment', {
      'TextActivity': 7,
      'ListActivity': 2,
    });
    expect(find.text('TextActivity  7'), findsOneWidget);
    expect(find.text('ListActivity  2'), findsOneWidget);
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
