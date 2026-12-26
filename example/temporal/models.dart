import 'package:fetch_quest/temporal.dart';

// These are the app's types, independent of the GraphQL wire format.
final class const ServiceDay(final DateTime date) {
  // A calendar day uses the same fields for comparison and serialization.
  ({int year, int month, int day}) get fields =>
      (year: date.year, month: date.month, day: date.day);

  @override
  bool operator ==(Object other) =>
      other is ServiceDay && fields == other.fields;

  @override
  int get hashCode => fields.hashCode;
}

final class const ClockTime(final int hour, final int minute) {
  ({int hour, int minute}) get fields => (hour: hour, minute: minute);

  @override
  bool operator ==(Object other) =>
      other is ClockTime && fields == other.fields;

  @override
  int get hashCode => fields.hashCode;
}

final _day = DateAdapter<ServiceDay>(
  fromParts: (year, month, day) => ServiceDay(DateTime.utc(year, month, day)),
  toParts: (value) => value.fields,
);
final _time = TimeAdapter<ClockTime>(
  fromParts: ClockTime.new,
  toParts: (value) => value.fields,
);

// Keep the existing public names in the scalar configuration.
final readDay = _day.read;
final writeDay = _day.write;
final readClock = _time.read;
final writeClock = _time.write;
