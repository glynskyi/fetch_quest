import 'package:fetch_quest/src/runtime/retry_after.dart';
import 'package:test/test.dart';

void main() {
  final received = DateTime.utc(2026, 12, 29, 0, 0, 0, 500);
  Duration? parse(String value) =>
      parseRetryAfter({'Retry-After': value}, receivedAt: received);

  test('accepts unsigned decimal seconds within the portable range', () {
    expect(parse('0'), Duration.zero);
    expect(parse('\t00042 '), const Duration(seconds: 42));
    expect(parse('9007199254'), const Duration(seconds: 9007199254));
    for (final value in [
      '9007199255',
      '18446744073709551616',
      '',
      ' ',
      '-1',
      '+1',
      '1.0',
      '1e2',
      '0x10',
      '1 2',
      '1\r\n',
      '４２',
    ]) {
      expect(parse(value), isNull, reason: value);
    }
    expect(parse('9' * 10000), isNull);
  });

  test('accepts one field only, including after header folding', () {
    expect(parseRetryAfter({}), isNull);
    expect(parseRetryAfter({'Retry-After': '1', 'retry-after': '1'}), isNull);
    expect(parse('1, 2'), isNull);
    expect(parse('Fri, 01 Jan 2027 00:00:00 GMT, 1'), isNull);
    expect(parse('1, Fri, 01 Jan 2027 00:00:00 GMT'), isNull);
  });

  test('reads all HTTP date forms using the UTC receipt time', () {
    for (final date in [
      ' Fri, 01 Jan 2027 00:00:00 GMT\t',
      'Friday, 01-Jan-27 00:00:00 GMT',
      'Fri Jan  1 00:00:00 2027',
    ]) {
      expect(
        parse(date),
        const Duration(days: 3) - const Duration(milliseconds: 500),
      );
    }
    expect(
      parse('Tue, 29 Feb 2028 12:34:56 GMT'),
      DateTime.utc(2028, 2, 29, 12, 34, 56).difference(received),
    );
    expect(parse('Sun, 06 Nov 1994 08:49:37 GMT'), Duration.zero);
    expect(parse('Sat, 01 Jan 2400 00:00:00 GMT'), isNull);
  });

  test('two-digit dates more than 50 years ahead refer to the past', () {
    expect(
      parse('Tuesday, 29-Dec-76 00:00:00 GMT'),
      DateTime.utc(2076, 12, 29).difference(received),
    );
    expect(parse('Wednesday, 29-Dec-76 00:00:01 GMT'), Duration.zero);
  });

  test('a leap second keeps the weekday of the date in the header', () {
    const header = 'Sat, 31 Dec 2016 23:59:60 GMT';
    expect(parse(header), Duration.zero);
    expect(
      parseRetryAfter({
        'retry-after': header,
      }, receivedAt: DateTime.utc(2016, 12, 31, 23, 59, 58)),
      const Duration(seconds: 2),
    );
    expect(parse('Sun, 31 Dec 2016 23:59:60 GMT'), isNull);
    expect(parse('Sat, 31 Dec 2016 22:59:60 GMT'), isNull);
    expect(parse('Fri, 30 Dec 2016 23:59:60 GMT'), isNull);
  });

  test('rejects invalid HTTP dates without normalizing components', () {
    for (final date in [
      '2027-01-01T00:00:00Z',
      'Fri, 01 Jan 2027 00:00:00 UTC',
      'Sat, 01 Jan 2027 00:00:00 GMT',
      'Fri, 01 Xxx 2027 00:00:00 GMT',
      'Fri, 1 Jan 2027 00:00:00 GMT',
      'Sat, 31 Apr 2027 00:00:00 GMT',
      'Mon, 29 Feb 2027 00:00:00 GMT',
      'Sat, 01 Jan 2027 24:00:00 GMT',
      'Fri, 01 Jan 2027 00:60:00 GMT',
      'Fri, 01 Jan 2027 00:00:61 GMT',
      'Fri, 01 Jan 2027 00:00:00 GMT\n',
    ]) {
      expect(parse(date), isNull, reason: date);
    }
  });
}
