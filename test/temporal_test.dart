import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/temporal.dart';
import 'package:test/test.dart';

import '../example/temporal/schedule.g.dart';

typedef _Json = Map<String, Object?>;

final class _Timetable
    implements GraphQLTransport, GraphQLSubscriptionTransport {
  final requests = <GraphQLRequest>[];
  final departures = <_Json>[];

  @override
  Future<_Json> send(GraphQLRequest request) async {
    requests.add(request);
    return {
      'data': {'departure': departures.single},
    };
  }

  @override
  Stream<_Json> subscribe(GraphQLRequest request) {
    requests.add(request);
    return Stream.fromIterable([
      for (final departure in departures)
        {
          'data': {'departureChanged': departure},
        },
    ]);
  }
}

void main() {
  test('round trips canonical dates at year and leap day boundaries', () {
    for (final text in [
      '0001-01-01',
      '0099-02-28',
      '1900-03-01',
      '2000-02-29',
      '2040-02-29',
      '2400-02-29',
      '9999-12-31',
    ]) {
      final day = readDate(text);
      expect(day.isUtc, isTrue);
      expect(writeDate(day), text);
    }
    expect(readDate('2040-02-29'), DateTime.utc(2040, 2, 29));
  });

  test('rejects invalid dates and noncanonical spellings', () {
    for (final value in [
      null,
      20400229,
      '0000-01-01',
      '1900-02-29',
      '2041-02-29',
      '2100-02-29',
      '2040-02-30',
      '2040-00-01',
      '2040-13-01',
      '2040-01-00',
      '2040-04-31',
      '2040-2-29',
      '+040-02-29',
      '2040-02-29\n',
      '2040-02-29T00:00:00Z',
      '2040-02-2９',
    ]) {
      expect(() => readDate(value), throwsFormatException, reason: '$value');
    }
  });

  test('writeDate never changes the zone or truncates the time', () {
    for (final date in [
      DateTime(2040),
      DateTime.utc(0),
      DateTime.utc(10000),
      DateTime.utc(2040, 1, 1, 1),
      DateTime.utc(2040, 1, 1, 0, 1),
      DateTime.utc(2040, 1, 1, 0, 0, 1),
      DateTime.utc(2040, 1, 1, 0, 0, 0, 1),
      DateTime.utc(2040, 1, 1, 0, 0, 0, 0, 1),
    ]) {
      expect(() => writeDate(date), throwsArgumentError, reason: '$date');
    }
  });

  test('every minute in a day round trips', () {
    for (var minute = 0; minute < Duration.minutesPerDay; minute++) {
      final time = Duration(minutes: minute);
      expect(readTime(writeTime(time)), time);
    }
    expect(writeTime(Duration.zero), '00:00');
    expect(writeTime(const Duration(minutes: 1439)), '23:59');
  });

  test('rejects invalid times, offsets and sub-minute precision', () {
    for (final value in [
      null,
      1200,
      '24:00',
      '25:61',
      '12:60',
      '-1:00',
      '9:05',
      '01:02:00',
      '01:02Z',
      '01:02+01:00',
      '01:02\n',
      ' 1:02',
    ]) {
      expect(() => readTime(value), throwsFormatException, reason: '$value');
    }
    for (final time in const [
      Duration(microseconds: -1),
      Duration(microseconds: 1),
      Duration(seconds: 59),
      Duration(days: 1),
    ]) {
      expect(() => writeTime(time), throwsArgumentError);
    }
  });

  test('explains invalid times without quoting inputs', () {
    for (final (input, message) in [
      ('9:00', 'two digits'),
      ('24:00', '00 to 23'),
      ('09:60', '00 to 59'),
    ]) {
      expect(
        () => readTime(input),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'reason',
            allOf(contains(message), isNot(contains(input))),
          ),
        ),
      );
    }
    expect(
      () => writeTime(const Duration(seconds: 1)),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'reason',
          contains('whole'),
        ),
      ),
    );
  });

  group('generated timetable client', () {
    final day = DateTime.utc(2040, 2, 29);
    final query = NextDeparture(day: day, after: const Duration(hours: 9));
    const valid = {'day': '2040-02-29', 'time': '09:45'};
    final invalidResponse = isA<GraphQLProtocolException>()
        .having((e) => e.requestStage, 'stage', GraphQLRequestStage.response)
        .having((e) => e.cause, 'cause', isA<FormatException>());
    late _Timetable server;
    late GraphQLClient client;

    setUp(() {
      server = _Timetable();
      client = GraphQLClient(server, subscriptionTransport: server);
      addTearDown(client.close);
    });

    test('sends canonical variables and returns typed fields', () async {
      server.departures.add(valid);
      final result = await client.execute(query);
      expect(server.requests.single.variables, {
        'day': '2040-02-29',
        'after': '09:00',
      });
      expect(result.dataOrThrow.departure.day, day);
      expect(
        result.dataOrThrow.departure.time,
        const Duration(hours: 9, minutes: 45),
      );
    });

    test(
      'bad variables fail before a request or subscription starts',
      () async {
        Matcher invalidVariable(String scalar, String path) =>
            isA<GraphQLProtocolException>()
                .having(
                  (e) => e.requestStage,
                  'stage',
                  GraphQLRequestStage.beforeSend,
                )
                .having(
                  (e) => e.cause,
                  'cause',
                  isA<ScalarEncodingException>()
                      .having((e) => e.scalar, 'scalar', scalar)
                      .having((e) => e.path, 'path', path)
                      .having((e) => e.cause, 'original', isArgumentError),
                );
        await expectLater(
          client.execute(
            NextDeparture(day: day, after: const Duration(hours: 24)),
          ),
          throwsA(invalidVariable('Time', r'NextDeparture.$after')),
        );
        await expectLater(
          client.subscribe(WatchDepartures(day: DateTime(2040))),
          emitsInOrder([
            emitsError(invalidVariable('Date', r'WatchDepartures.$day')),
            emitsDone,
          ]),
        );
        expect(server.requests, isEmpty);
      },
    );

    test(
      'exposes the original response when a query has an invalid date',
      () async {
        final invalid = {...valid, 'day': '2041-02-29'};
        server.departures.add(invalid);
        await expectLater(
          client.execute(query),
          throwsA(
            invalidResponse.having(
              (e) => e.rawResult?.data?['departure'],
              'departure',
              invalid,
            ),
          ),
        );
      },
    );

    test('ends the subscription on the first invalid update', () async {
      server.departures.addAll([
        valid,
        {...valid, 'time': '25:61'},
        valid,
      ]);
      await expectLater(
        client.subscribe(WatchDepartures(day: day)),
        emitsInOrder([
          isA<GraphQLResult<WatchDeparturesData>>().having(
            (r) => r.dataOrThrow.departureChanged.day,
            'day',
            day,
          ),
          emitsError(
            invalidResponse
                .having(
                  (e) => e.message,
                  'message',
                  allOf(
                    contains('departureChanged.time'),
                    contains('00 to 23'),
                    isNot(contains('25:61')),
                  ),
                )
                .having(
                  (e) => e.cause,
                  'cause',
                  isA<ResponseDecodingException>()
                      .having((e) => e.scalar, 'scalar', 'Time')
                      .having((e) => e.path, 'path', [
                        'departureChanged',
                        'time',
                      ])
                      .having(
                        (e) => e.cause,
                        'original',
                        isA<FormatException>(),
                      ),
                ),
          ),
          emitsDone,
        ]),
      );
      expect(server.requests.single.variables, {'day': '2040-02-29'});
    });
  });
}
