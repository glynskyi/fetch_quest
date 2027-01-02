// Only framework-defined messages may cross the codec error boundary.
enum TimeIssue {
  format('Expected HH:mm with two digits per field.'),
  hour('Expected an hour from 00 to 23.'),
  minute('Expected a minute from 00 to 59.'),
  range('Expected a time from 00:00 through 23:59.'),
  precision('Expected a whole number of minutes.');

  const TimeIssue(this.message);
  final String message;
}

final class InvalidTimeInput extends FormatException {
  InvalidTimeInput(this.issue) : super(issue.message);
  final TimeIssue issue;
}

final class InvalidTimeArgument extends ArgumentError {
  InvalidTimeArgument(this.issue) : super(issue.message);
  final TimeIssue issue;
}

String timeIssueDetail(Object? error) => switch (error) {
  InvalidTimeInput(:final issue) ||
  InvalidTimeArgument(:final issue) => ' ${issue.message}',
  _ => '',
};
