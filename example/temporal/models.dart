import 'package:fetch_quest/temporal.dart';

// These are the app's types, independent of the GraphQL wire format.
final class const ServiceDay(final DateTime date);
final class const ClockTime(final int hour, final int minute);

final _day = DateAdapter<ServiceDay>(
  fromParts: (year, month, day) => ServiceDay(DateTime.utc(year, month, day)),
  toParts: (value) =>
      (year: value.date.year, month: value.date.month, day: value.date.day),
);
final _time = TimeAdapter<ClockTime>(
  fromParts: ClockTime.new,
  toParts: (value) => (hour: value.hour, minute: value.minute),
);

// Keep the existing public names in the scalar configuration.
final readDay = _day.read;
final writeDay = _day.write;
final readClock = _time.read;
final writeClock = _time.write;
