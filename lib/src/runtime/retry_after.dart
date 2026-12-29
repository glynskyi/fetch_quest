// Duration stores microseconds. Stay within the exact integer range of
// JavaScript even when parsing on the VM.
const _maxMicroseconds = 9007199254740991;
const _maxSeconds = _maxMicroseconds ~/ Duration.microsecondsPerSecond;

// Ignore leading zeroes before parsing to avoid platform-specific overflow.
final _seconds = RegExp(r'^[ \t]*0*([0-9]{1,10})[ \t]*$');

/// Reads one field by lowercase name, ignoring case and rejecting duplicates.
/// Injected clients may preserve the original spelling of response headers.
String? singleHeader(Map<String, String> headers, String header) {
  String? value;
  for (final name in headers.keys) {
    if (name.length != header.length || name.toLowerCase() != header) continue;
    if (value != null) return null;
    value = headers[name];
  }
  return value;
}

/// Parses a single Retry-After field at response header receipt.
Duration? parseRetryAfter(Map<String, String> headers, {DateTime? receivedAt}) {
  final value = singleHeader(headers, 'retry-after');
  if (value == null) return null;

  final digits = _seconds.firstMatch(value);
  if (digits != null) {
    final seconds = int.parse(digits[1]!);
    return seconds <= _maxSeconds ? Duration(seconds: seconds) : null;
  }

  final match =
      _imfFixdate.firstMatch(value) ??
      _rfc850.firstMatch(value) ??
      _asctime.firstMatch(value);
  if (match == null) return null;
  final now = (receivedAt ?? DateTime.now()).toUtc();
  final date = _httpDate(match, now);
  if (date == null) return null;
  if (!date.isAfter(now)) return Duration.zero;
  final delay = date.difference(now);
  return delay.inMicroseconds <= _maxMicroseconds ? delay : null;
}

// RFC 9110 section 5.6.7. Match the entire field, including the comma in a
// date, so comma-joined duplicate fields cannot be mistaken for one value.
const _time =
    r'(?<hour>[01]\d|2[0-3]):(?<minute>[0-5]\d):(?<second>[0-5]\d|60)';
final _imfFixdate = RegExp(
  r'^[ \t]*(?<weekday>[A-Z][a-z]{2}), (?<day>\d\d) (?<month>[A-Z][a-z]{2}) '
  r'(?<year>\d{4}) '
  '$_time'
  r' GMT[ \t]*$',
);
final _rfc850 = RegExp(
  r'^[ \t]*(?<weekday>[A-Z][a-z]{5,8}), (?<day>\d\d)-(?<month>[A-Z][a-z]{2})-'
  r'(?<year>\d\d) '
  '$_time'
  r' GMT[ \t]*$',
);
final _asctime = RegExp(
  r'^[ \t]*(?<weekday>[A-Z][a-z]{2}) (?<month>[A-Z][a-z]{2}) (?<day>[ \d]\d) '
  '$_time'
  r' (?<year>\d{4})[ \t]*$',
);

final _months = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');
final _weekdays = 'Monday Tuesday Wednesday Thursday Friday Saturday Sunday'
    .split(' ');

DateTime? _httpDate(RegExpMatch match, DateTime now) {
  String field(String name) => match.namedGroup(name)!;
  final month = _months.indexOf(field('month')) + 1;
  if (month == 0) return null;
  final day = int.parse(field('day'));
  final shortYear = field('year').length == 2;
  var year = int.parse(field('year'));
  if (shortYear) {
    // A two-digit year can refer to at most 50 years in the future.
    year += (now.year + 50 - year) ~/ 100 * 100;
  }
  // Validate a leap second against the original calendar day and weekday.
  final second = int.parse(field('second'));
  var date = DateTime.utc(
    year,
    month,
    day,
    int.parse(field('hour')),
    int.parse(field('minute')),
    second == 60 ? 59 : second,
  );
  if (shortYear && date.isAfter(now.copyWith(year: now.year + 50))) {
    date = date.copyWith(year: year - 100);
  }
  // DateTime normalizes impossible dates such as 31 April into the next month.
  if (date.year < 1900 || date.month != month || date.day != day) return null;
  final weekday = _weekdays[date.weekday - 1];
  if (field('weekday') != (shortYear ? weekday : weekday.substring(0, 3))) {
    return null;
  }
  if (second == 60) {
    final next = date.add(const Duration(seconds: 1));
    return next.month == date.month ? null : next;
  }
  return date;
}
