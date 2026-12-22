import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/catalog.dart';
import 'package:framecast/pulse.dart';
import 'package:framecast/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'merges updates and posts by local time and handles unknown types',
    (tester) async {
      final items = List<Activity>.unmodifiable(<Activity>[
        Activity(
          kind: 'ListActivity',
          label: 'Manga update',
          time: DateTime(2026, 12, 21, 12, 13, 14).toUtc(),
          likes: 0,
          replies: 1,
        ),
        const Activity(
          kind: 'FutureActivity',
          label: 'Other activity',
          likes: 0,
          replies: 0,
        ),
        Activity(
          kind: 'TextActivity',
          label: 'Post',
          time: DateTime(2026, 12, 21, 12, 13, 15).toUtc(),
          likes: 1234,
          replies: 24,
        ),
      ]);
      for (final width in [280.0, 1240.0]) {
        await tester.binding.setSurfaceSize(Size(width, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: frameTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: CommunityPulse(activities: items),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('ActivityUnion'), findsOneWidget);
        expect(find.text('12:13:15'), findsOneWidget);
        expect(find.text('12:13:14'), findsOneWidget);
        expect(find.text('1,234'), findsOneWidget);
        expect(find.text('24'), findsOneWidget);
        expect(find.text('0'), findsOneWidget);
        double top(String type) => tester.getTopLeft(find.text(type)).dy;
        expect(top('TextActivity'), lessThan(top('ListActivity')));
        expect(top('ListActivity'), lessThan(top('FutureActivity')));
      }
    },
  );
}
