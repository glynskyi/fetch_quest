import 'package:fetch_quest/fetch_quest.dart';
import 'package:fetch_quest/temporal.dart';
import 'package:test/test.dart';

import '../example/temporal/adapted.dart' show DepartureKey, departureKey;
import '../example/temporal/models.dart';
import '../example/temporal/models.g.dart';
import '../example/temporal/reminder.dart' show ReminderServer;

typedef _Date = ({int year, int month, int day});

void main() {
  test(
    'an omitted reminder stays set and only explicit null clears it',
    () async {
      final server = ReminderServer();
      final client = GraphQLClient(server);
      addTearDown(client.close);
      const keep = UpdateReminder(patch: ReminderPatch());
      const clear = UpdateReminder(
        patch: ReminderPatch(time: Optional.value(null)),
      );
      expect(keep.variables, {'patch': <String, Object?>{}});
      expect(clear.variables, {
        'patch': {'time': null},
      });
      final kept = await client.execute(keep);
      expect(kept.dataOrThrow.updateReminder.time, const ClockTime(8, 0));
      final cleared = await client.execute(clear);
      expect(cleared.dataOrThrow.updateReminder.time, isNull);
      expect(server.requests, 2);
    },
  );

  test('every minute round-trips through the nullable reminder patch', () {
    for (var hour = 0; hour < 24; hour++) {
      for (var minute = 0; minute < 60; minute++) {
        final time = ClockTime(hour, minute);
        final update = UpdateReminder(
          patch: ReminderPatch(time: Optional.value(time)),
        );
        final text =
            '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
        final wire = update.variables['patch'];
        expect(wire, {'time': text});
        final result = update.decode({'updateReminder': wire});
        expect(result.updateReminder.time, time);
      }
    }
  });

  test(
    'invalid fields fail before send without clearing the reminder',
    () async {
      final server = ReminderServer();
      final client = GraphQLClient(server);
      addTearDown(client.close);
      for (final (hour, minute) in [
        (-1, 0),
        (24, 0),
        (1, -1),
        (8, 60),
        (-1, 60),
        (24, -1),
      ]) {
        final patch = ReminderPatch(
          time: Optional.value(ClockTime(hour, minute)),
        );
        await expectLater(
          client.execute(UpdateReminder(patch: patch)),
          throwsA(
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
                      .having((e) => e.scalar, 'scalar', 'Time')
                      .having(
                        (e) => e.path,
                        'path',
                        r'UpdateReminder.$patch.time',
                      )
                      .having(
                        (e) => e.cause,
                        'adapter failure',
                        isArgumentError,
                      ),
                ),
          ),
        );
      }
      expect(server.requests, 0);
      expect(server.time, '08:00');
      const corrected = ReminderPatch(time: Optional.value(ClockTime(9, 5)));
      final result = await client.execute(
        const UpdateReminder(patch: corrected),
      );
      expect(result.dataOrThrow.updateReminder.time, const ClockTime(9, 5));
      expect(server.time, '09:05');
      expect(server.requests, 1);
    },
  );

  test('cached reminders with seconds fail even when seconds are zero', () {
    const update = UpdateReminder(patch: ReminderPatch());
    for (final text in ['09:05:00', '09:05:30']) {
      expect(() => readClock(text), throwsFormatException);
      expect(
        () => update.decode({
          'updateReminder': {'time': text},
        }),
        throwsFormatException,
      );
    }
  });

  test('calendar keys normalize dates within each account', () {
    final morning = NextDeparture(
      day: ServiceDay(DateTime(2040, 2, 29, 0, 15)),
      after: const ClockTime(10, 0),
    );
    final restored = NextDeparture(
      day: readDay('2040-02-29'),
      after: readClock('10:00'),
    );
    final evening = NextDeparture(
      day: ServiceDay(DateTime(2040, 2, 29, 23, 45)),
      after: const ClockTime(10, 0),
    );
    final duplicate = NextDeparture(
      day: ServiceDay(DateTime(2040, 2, 29, 0, 15)),
      after: readClock('10:00'),
    );
    expect(duplicate, morning);
    expect(duplicate.hashCode, morning.hashCode);
    final key = departureKey('a', morning);
    expect(key, (accountId: 'a', day: '2040-02-29', after: '10:00'));
    final cache = <DepartureKey, String>{
      key: 'platform 1',
      departureKey('b', morning): 'platform 2',
    };
    for (final query in [restored, evening]) {
      expect(query.variables, morning.variables);
      expect(query.day, isNot(morning.day));
      expect(query, isNot(morning));
      expect(departureKey('a', query), key);
      expect(departureKey('a', query).hashCode, key.hashCode);
      expect(cache[departureKey('a', query)], 'platform 1');
      expect(cache[departureKey('b', query)], 'platform 2');
      expect(cache[departureKey('c', query)], isNull);
    }
    for (final query in [
      NextDeparture(day: readDay('2040-03-01'), after: morning.after),
      NextDeparture(day: morning.day, after: const ClockTime(10, 1)),
    ]) {
      expect(cache[departureKey('a', query)], isNull);
    }
    cache.removeWhere((key, _) => key.accountId == 'a');
    expect(cache[departureKey('a', restored)], isNull);
    expect(cache[departureKey('b', restored)], 'platform 2');
  });

  test('invalid text fails before invoking model constructors', () {
    final date = DateAdapter<_Date>(
      fromParts: (_, _, _) => fail('Invalid date reached the model'),
      toParts: (fields) => fields,
    );
    final time = TimeAdapter<ClockTime>(
      fromParts: (_, _) => fail('Invalid time reached the model'),
      toParts: (value) => (hour: value.hour, minute: value.minute),
    );
    for (final input in [
      null,
      2040,
      '2041-02-29',
      '2040-04-31',
      '0000-01-01',
    ]) {
      expect(() => date.read(input), throwsFormatException);
    }
    for (final input in [null, 123, '09:60', '9:30', '24:00', '25:61']) {
      expect(() => time.read(input), throwsFormatException);
    }
  });

  test('rejects invalid model fields before normalization', () {
    final dates = DateAdapter<_Date>(
      fromParts: (y, m, d) => (year: y, month: m, day: d),
      toParts: (fields) => fields,
    );
    for (final text in ['0001-01-01', '2000-02-29', '9999-12-31']) {
      expect(dates.write(dates.read(text)), text);
    }
    for (final (year, month, day) in [
      (0, 1, 1),
      (10000, 1, 1),
      (1900, 2, 29),
      (2040, 4, 31),
      (2040, 0, 1),
      (2040, 13, 1),
      (2040, 1, 0),
      (2040, 1, 32),
    ]) {
      expect(
        () => dates.write((year: year, month: month, day: day)),
        throwsArgumentError,
      );
    }
    for (final (hour, minute) in [
      (1, -1),
      (0, 60),
      (24, 0),
      (-1, 60),
      (23, 60),
    ]) {
      expect(() => writeClock(ClockTime(hour, minute)), throwsArgumentError);
    }
  });

  test('generated variables preserve the local calendar day at either end', () {
    for (final hour in [0, 23]) {
      final query = NextDeparture(
        day: ServiceDay(DateTime(2040, 2, 29, hour, 15)),
        after: ClockTime(hour, 59),
      );
      expect(query.variables, {
        'day': '2040-02-29',
        'after': hour == 0 ? '00:59' : '23:59',
      });
    }
  });

  test('generated stream values keep the application model types', () {
    final watch = WatchDepartures(day: readDay('2040-02-29'));
    for (final time in ['00:00', '23:59']) {
      final result = watch.decode({
        'departureChanged': {'day': '2040-02-29', 'time': time},
      }).departureChanged;
      final ServiceDay day = result.day;
      final ClockTime clock = result.time;
      expect(day.date, DateTime.utc(2040, 2, 29));
      expect(writeClock(clock), time);
    }
    expect(
      () => watch.decode({
        'departureChanged': {'day': '2040-02-29', 'time': '10:60'},
      }),
      throwsFormatException,
    );
  });

  test(
    'a malformed input blocks the POST, bad results fail on decode',
    () async {
      final transport = _Timetable();
      final client = GraphQLClient(transport);
      addTearDown(client.close);
      final day = readDay('2040-02-29');
      await expectLater(
        client.execute(NextDeparture(day: day, after: const ClockTime(1, -1))),
        throwsA(
          isA<GraphQLProtocolException>()
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.beforeSend,
              )
              .having(
                (e) => e.cause,
                'cause',
                isA<ScalarEncodingException>().having(
                  (e) => e.cause,
                  'original',
                  isArgumentError,
                ),
              ),
        ),
      );
      expect(transport.requests, 0);
      await expectLater(
        client.execute(NextDeparture(day: day, after: const ClockTime(0, 59))),
        throwsA(
          isA<GraphQLProtocolException>()
              .having(
                (e) => e.requestStage,
                'stage',
                GraphQLRequestStage.response,
              )
              .having((e) => e.cause, 'cause', isFormatException),
        ),
      );
      expect(transport.requests, 1);
    },
  );
}

final class _Timetable implements GraphQLTransport {
  int requests = 0;
  @override
  Future<Map<String, Object?>> send(GraphQLRequest request) async {
    requests++;
    return {
      'data': {
        'departure': {'day': '2041-02-29', 'time': '12:00'},
      },
    };
  }
}
