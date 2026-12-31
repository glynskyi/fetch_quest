import 'dart:convert';

import 'package:fetch_quest/fetch_quest.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:framecast/data/catalog.dart';
import 'package:framecast/main.dart';
import 'package:framecast/score_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures.dart';

const _longTitle =
    'The Last Train from the Observatory at the Far Edge of the Universe';

final class _Transport implements GraphQLTransport {
  final requests = <GraphQLRequest>[];
  Map<String, Object?>? nextResponse;
  bool failNext = false;
  bool stallNext = false;

  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    requests.add(request);
    if (nextResponse case final response?) {
      nextResponse = null;
      return response;
    }
    if (stallNext) {
      stallNext = false;
      await request.abortTrigger!;
    }
    if (failNext) {
      failNext = false;
      throw Exception('Offline');
    }
    return {
      'data': {
        'catalog': {
          'pageInfo': {'hasNextPage': request.variables['page'] == 1},
          'media': [
            for (final (index, name) in ['Orbit', _longTitle].indexed)
              {
                ...mediaDefaults(),
                'id': index + 1,
                'title': {'native': null, 'romaji': null, 'english': name},
                'startDate': {'year': 2026},
                'genres': ['Science Fiction', 'Adventure', 'Drama', 'Mystery'],
                'synopsis': 'Journey ${index + 1} begins.',
                'score': 73 + index,
                'stats': {
                  'scoreDistribution': [
                    {'score': 80, 'amount': 10 + index},
                  ],
                },
              },
          ],
        },
      },
    };
  }
}

Future<void> _launch(
  WidgetTester tester,
  Size size,
  _Transport transport,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final client = GraphQLClient(transport);
  addTearDown(client.close);
  await tester.pumpWidget(Framecast(services: services(client: client)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Use the app's font metrics for narrow layout checks.
    final font = FontLoader('Manrope')
      ..addFont(rootBundle.load('assets/Manrope.ttf'));
    await font.load();
  });

  test('the component owns one catalog and closes its own client', () async {
    final app = services();
    addTearDown(app.dispose);
    await app.validate();
    expect(app<Catalog>(), same(app<Catalog>()));
    final client = app<GraphQLClient>();
    await app.dispose();
    await expectLater(
      client.executeRaw('query Probe { __typename }'),
      throwsStateError,
    );
  });

  testWidgets(
    'replacing and unmounting Framecast leave a borrowed client usable',
    (tester) async {
      final transport = _Transport();
      final client = GraphQLClient(transport);
      addTearDown(client.close);
      final first = services(client: client);
      final second = services(client: client);
      await tester.pumpWidget(Framecast(services: first));
      await tester.pumpAndSettle();
      await tester.pumpWidget(Framecast(services: second));
      await tester.pumpAndSettle();
      expect(() => first<Catalog>(), throwsStateError);
      expect(transport.requests, hasLength(2));
      expect(find.text('Explore anime'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(() => second<Catalog>(), throwsStateError);
      await Catalog(client)
          .load(medium: Medium.anime, ranking: Ranking.trending, page: 1);
      expect(transport.requests, hasLength(3));
    },
  );

  testWidgets('partial titles display every warning until refresh', (
    tester,
  ) async {
    final transport = _Transport()
      ..nextResponse = {
        'data': {
          'catalog': {
            'pageInfo': null,
            'media': [
              {
                ...mediaDefaults(),
                'id': 7,
                'title': {'native': null, 'romaji': null, 'english': 'Dawn'},
              },
            ],
          },
        },
        'errors': [
          {'message': 'Banner unavailable'},
          {'message': 'Cover unavailable'},
        ],
      };
    await _launch(tester, const Size(1440, 900), transport);
    expect(find.text('Dawn'), findsWidgets);
    expect(find.text('Banner unavailable\nCover unavailable'), findsOneWidget);
    await _tap(tester, find.byTooltip('Refresh results'));
    expect(find.textContaining('unavailable'), findsNothing);
    expect(find.text('Orbit'), findsWidgets);
  });

  testWidgets('missing catalog and empty partial pages allow manual retry', (
    tester,
  ) async {
    final transport = _Transport()
      ..nextResponse = {
        'data': {'catalog': null},
      };
    await _launch(tester, const Size(320, 640), transport);
    expect(find.textContaining('returned no catalog'), findsOneWidget);
    transport.nextResponse = {
      'data': {
        'catalog': {'pageInfo': null, 'media': []},
      },
      'errors': [
        {'message': 'Catalog unavailable'},
      ],
    };
    await _tap(tester, find.text('Retry'));
    expect(find.text('Catalog unavailable'), findsOneWidget);
    await _tap(tester, find.text('Retry'));
    expect(transport.requests, hasLength(3));
    expect(find.text('Explore anime'), findsOneWidget);
  });

  testWidgets('a timed-out query waits for a manual retry', (tester) async {
    final transport = _Transport()..stallNext = true;
    final client = GraphQLClient(
      transport,
      requestTimeout: const Duration(seconds: 1),
    );
    addTearDown(client.close);
    await tester.pumpWidget(Framecast(services: services(client: client)));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 1));
    expect(transport.requests.single.isAborted, isTrue);
    expect(find.textContaining('AniList took too long'), findsOneWidget);
    await _tap(tester, find.text('Retry'));
    expect(transport.requests, hasLength(2));
    expect(
      transport.requests.last.variables,
      transport.requests.first.variables,
    );
    expect(transport.requests.last.isAborted, isFalse);
    expect(find.text('Explore anime'), findsOneWidget);
  });

  for (final size in [const Size(320, 640), const Size(1440, 900)]) {
    group('${size.width.toInt()}px', () {
      testWidgets('browse, search, sort, page and inspect the request', (
        tester,
      ) async {
        final transport = _Transport();
        await _launch(tester, size, transport);
        const initial = {
          'medium': 'ANIME',
          'sort': 'TRENDING_DESC',
          'page': 1,
          'withPulse': true,
        };
        expect(transport.requests.single.variables, initial);
        await _tap(tester, find.text('Manga'));
        final manga = {...initial, 'medium': 'MANGA'};
        expect(transport.requests.last.variables, manga);

        await tester.enterText(find.byType(TextField), '  orbit  ');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.text('Results for “orbit”'), findsOneWidget);
        final search = {...manga, 'search': 'orbit', 'withPulse': false};
        expect(transport.requests.last.variables, search);

        await _tap(tester, find.text('Top rated'));
        final ranked = {...search, 'sort': 'SCORE_DESC'};
        expect(transport.requests.last.variables, ranked);
        await _tap(tester, find.byTooltip('Next page'));
        expect(find.text('Page 2'), findsOneWidget);
        expect(transport.requests.last.variables, {...ranked, 'page': 2});

        await _tap(tester, find.text('Query'));
        expect(find.text('Query inspector'), findsOneWidget);
        final code = tester.widgetList<SelectableText>(
          find.byType(SelectableText),
        );
        expect(
          jsonDecode(code.first.textSpan!.toPlainText()),
          transport.requests.last.variables,
        );
        expect(code.last.textSpan!.toPlainText(), contains('query Discover'));
        await _tap(tester, find.byTooltip('Close inspector'));
        await _tap(tester, find.byTooltip('Previous page'));
        expect(transport.requests.last.variables, ranked);
        await _tap(tester, find.byTooltip('Clear search'));
        expect(transport.requests.last.variables, {
          ...manga,
          'sort': 'SCORE_DESC',
        });
        expect(find.text('Explore manga'), findsOneWidget);
      });

      testWidgets(
        'retry, select a poster, inspect its chart and open details',
        (tester) async {
          final transport = _Transport()..failNext = true;
          await _launch(tester, size, transport);
          expect(find.textContaining('Could not load data'), findsOneWidget);
          await _tap(tester, find.text('Retry'));
          expect(
            transport.requests.last.variables,
            transport.requests.first.variables,
          );
          expect(find.text('10 votes'), findsOneWidget);
          await _tap(tester, find.text(_longTitle));
          expect(find.text(_longTitle), findsNWidgets(2));
          expect(find.text('11 votes'), findsOneWidget);
          final chart = find.byType(ScoreChart);
          await tester.ensureVisible(chart);
          await tester.pumpAndSettle();
          final bucket = find.descendant(of: chart, matching: find.text('80'));
          await tester.tapAt(tester.getCenter(bucket) - const Offset(0, 50));
          await tester.pumpAndSettle();
          expect(find.text('Score 80 · 11 votes'), findsOneWidget);
          await _tap(tester, find.text('View details'));
          expect(find.text('Journey 2 begins.'), findsOneWidget);
          await _tap(tester, find.byTooltip('Close details'));
          expect(find.byType(Dialog), findsNothing);
          await _tap(tester, find.byTooltip('Previous title'));
          expect(find.text('10 votes'), findsOneWidget);
          expect(transport.requests, hasLength(2));
        },
      );
    });
  }
}
