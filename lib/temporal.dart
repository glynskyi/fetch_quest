/// Opt-in codecs for calendar dates and minute-precision times of day.
///
/// Map custom GraphQL scalars to these functions in your scalar YAML file.
/// The date and time carry no time zone or UTC offset on the wire.
library;

final _date = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
final _time = RegExp(r'^[0-9]{2}:[0-9]{2}$');

/// Decodes a Gregorian `YYYY-MM-DD` date as midnight UTC.
///
/// Throws [FormatException] for invalid dates, years outside 0001–9999,
/// non-string values and any other spelling, including timestamps.
DateTime readDate(Object? value) {
  if (value is String && value.length == 10 && _date.hasMatch(value)) {
    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8));
    // DateTime rolls invalid days and months forward or backward.
    final date = DateTime.utc(year, month, day);
    if (year > 0 &&
        date.year == year &&
        date.month == month &&
        date.day == day) {
      return date;
    }
  }
  throw const FormatException('Expected a valid YYYY-MM-DD date.');
}

/// Encodes a calendar date as `YYYY-MM-DD`, the inverse of [readDate].
///
/// Throws [ArgumentError] unless [date] is exactly midnight UTC in years
/// 0001–9999. The encoder never shifts a local date or discards time fields.
String writeDate(DateTime date) {
  if (!date.isUtc ||
      date.year < 1 ||
      date.year > 9999 ||
      date.hour != 0 ||
      date.minute != 0 ||
      date.second != 0 ||
      date.millisecond != 0 ||
      date.microsecond != 0) {
    throw ArgumentError('Expected midnight UTC in years 0001–9999.');
  }
  final year = date.year.toString().padLeft(4, '0');
  return '$year-${_two(date.month)}-${_two(date.day)}';
}

/// Decodes a 24-hour `HH:mm` time as whole minutes since midnight.
///
/// Throws [FormatException] unless the input is a string from `00:00`
/// through `23:59` with exactly two digits in each field.
Duration readTime(Object? value) {
  if (value is String && value.length == 5 && _time.hasMatch(value)) {
    final hour = int.parse(value.substring(0, 2));
    final minute = int.parse(value.substring(3));
    if (hour < 24 && minute < 60) {
      return Duration(hours: hour, minutes: minute);
    }
  }
  throw const FormatException('Expected a valid HH:mm time.');
}

/// Encodes a time of day as `HH:mm`, the inverse of [readTime].
///
/// Throws [ArgumentError] for negative durations, values of a day or more,
/// and values that would lose sub-minute precision.
String writeTime(Duration time) {
  if (time.isNegative ||
      time >= const Duration(days: 1) ||
      time.inMicroseconds % Duration.microsecondsPerMinute != 0) {
    throw ArgumentError('Expected whole minutes from 00:00 through 23:59.');
  }
  return '${_two(time.inHours)}:${_two(time.inMinutes % 60)}';
}

String _two(int number) => number.toString().padLeft(2, '0');

/// Maps a strict Gregorian date to an existing application type [T].
///
/// [fromParts] receives a valid calendar date. [toParts] returns its original
/// calendar fields, including when a model uses a local DateTime internally.
/// Do not convert an instant to UTC before extracting those fields.
final class const DateAdapter<T extends Object>({
  required final T Function(int year, int month, int day) fromParts,
  required final ({int year, int month, int day}) Function(T value) toParts,
}) {
  /// Decodes `YYYY-MM-DD`. Invalid input fails before [fromParts] is called.
  T read(Object? input) {
    final date = readDate(input);
    return fromParts(date.year, date.month, date.day);
  }

  /// Encodes the model's date, throwing [ArgumentError] for invalid fields.
  String write(T value) {
    final (:year, :month, :day) = toParts(value);
    if (year >= 1 &&
        year <= 9999 &&
        month >= 1 &&
        month <= 12 &&
        day >= 1 &&
        day <= 31) {
      final date = DateTime.utc(year, month, day);
      if (date.day == day) return writeDate(date);
    }
    throw ArgumentError('Expected a valid Gregorian date in years 0001–9999.');
  }
}

/// Maps a strict minute-precision time to an existing application type [T].
///
/// [fromParts] receives a valid 24-hour time. [toParts] supplies the hour and
/// minute separately so that invalid fields cannot roll into the next hour.
final class const TimeAdapter<T extends Object>({
  required final T Function(int hour, int minute) fromParts,
  required final ({int hour, int minute}) Function(T value) toParts,
}) {
  /// Decodes `HH:mm`. Invalid input fails before [fromParts] is called.
  T read(Object? input) {
    final time = readTime(input);
    return fromParts(time.inHours, time.inMinutes % 60);
  }

  /// Encodes the model's time, throwing [ArgumentError] for invalid fields.
  String write(T value) {
    final (:hour, :minute) = toParts(value);
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      throw ArgumentError('Expected hour 0–23 and minute 0–59.');
    }
    return '${_two(hour)}:${_two(minute)}';
  }
}
