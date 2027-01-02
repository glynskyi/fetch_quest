# Custom scalars

A schema can declare `scalar Instant` and return `Instant!` as an ISO 8601 string. To work with `DateTime` in generated Dart, add two public top-level functions to `lib/codecs.dart`.

```dart
DateTime readInstant(String text) => DateTime.parse(text);
String writeInstant(DateTime value) => value.toUtc().toIso8601String();
```

Save the mapping in `scalars.yaml`. The file contains a single `scalars` block. Each mapping requires the four keys below. The optional keys are `typeImport` and `rejectNullEncoding`.

```yaml
scalars:
  Instant:
    type: DateTime
    import: codecs.dart
    fromJsonFunctionName: readInstant
    toJsonFunctionName: writeInstant
```

Run the generator with the same mapping file for validation, generation and CI checks.

```sh
dart run fetch_quest validate --schema schema.graphql --scalars scalars.yaml operations.graphql
dart run fetch_quest generate --schema schema.graphql --scalars scalars.yaml --output lib/operations.g.dart operations.graphql
dart run fetch_quest generate --schema schema.graphql --scalars scalars.yaml --output lib/operations.g.dart --check operations.graphql
```

Relative import paths resolve from the generated Dart file. You can also use package URIs such as `package:calendar/codecs.dart`. The library named by `import` must export both functions.

## Prevent accidental clears

Some form converters return null when parsing fails. In a patch mutation,
that can erase a saved value. Set `rejectNullEncoding: true` on the scalar
and regenerate with the CLI or build_runner. In Dart, pass the same boolean
to `ScalarMapping`.

```yaml
scalars:
  SeatCount:
    type: String
    import: seats.dart
    fromJsonFunctionName: readSeats
    toJsonFunctionName: writeSeats
    rejectNullEncoding: true
```

The [batch update](../example/patch/update.dart) uses a nullable `capacity`
field. Run `dart run example/patch/update.dart` from the repository root.

| Dart input | Effect with the check enabled |
| --- | --- |
| Omitted | Leave the key out. |
| `Optional.value(null)` | Send an explicit null without calling the encoder. |
| `Optional.value('120')` | Send the number `120`. |
| `Optional.value('twelve')` | Reject the update before sending it. |

The default is `false`, which allows a nullable position to accept an
encoder's null result. Non-null positions always reject it. These rules
also apply to list elements.

When an encoder throws or returns a forbidden null, reading `variables`
throws `ScalarEncodingException`, a subtype of `FormatException`.
Its `scalar` identifies the GraphQL type. Its `path` uses the operation name,
original variable and field names, and zero-based list indices. For example,
`UpdateShows.$shows[1].capacity` points to the second show. Calling an input's
`toJson()` directly starts the path with the GraphQL input type.

The client reports `GraphQLProtocolException` at
`GraphQLRequestStage.beforeSend` with the encoding exception as its cause.
The encoding exception's own `cause` holds the original codec error, or
null for a forbidden null result. Log the path and scalar name only.
The original error may contain private input.

## Audit nullable inputs

Use the audit to review a project before enabling `rejectNullEncoding`.
For example, the following commands validate the same project in two modes.

```sh
dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --audit-scalars
dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --fail-on-scalar-risk
```

The first command reports findings and exits successfully for a valid
project. The second runs the audit and exits with status 1 if it finds any
risks. Either way, validation errors still fail the command. Ordinary
`validate` skips the audit. Neither option writes files or runs Dart codecs.

Try it on the [batch update](../example/patch) from the repository root.

```sh
dart run fetch_quest validate --schema example/patch/schema.graphql --scalars example/patch/scalars.yaml --audit-scalars example/patch/update.graphql
```

The checked-in mapping has its guard enabled, so the count is zero. With
`rejectNullEncoding` omitted or set to `false`, the audit prints this warning
to stderr and a count of one risk to stdout.

```text
fetch_quest: warning: example/patch/scalars.yaml:2:3: UpdateShows.$shows[].capacity accepts a null result from the SeatCount encoder. Consider rejectNullEncoding: true for SeatCount.
```

A finding means the mapping permits a null result. Review the encoder to
decide whether that behavior is deliberate. To guard the field, enable
`rejectNullEncoding` for the scalar and regenerate. You can still send an
explicit null. A mapping applies to every use of its scalar in that project.

In both text views, the file, line and column point to the scalar key. An
absolute path is shortened to its filename. If the file label is unsafe to
print, the warning uses `scalar mapping` and keeps the coordinates.

The audit starts at each operation variable. It uses GraphQL names and
`[]` for a list element, so it needs no request values. For each variable it
shows one example per affected input field. It takes the fewest field steps,
breaking ties in declaration order. Shared types and recursive references
therefore stay finite. For example, if `delivery` and `billing` both use
`Address`, a finding at `delivery.zip` also applies to `billing.zip`.

Only the nullability of the scalar itself matters. A nullable list of
`[SeatCount!]` already rejects a null encoder result for every item. The
items of `[SeatCount]!` need review. A selected OneOf member is required,
and its list elements keep their declared nullability. Response fields,
unmapped types, literals and unused inputs produce no findings.

For a programmatic check, supply `onScalarRisk` to `validate`, `validateSources`
or `FetchQuestProject.validate`. The callback receives records after all
documents validate. The ordinary validation counts stay the same.

```dart
import 'package:fetch_quest/config.dart';
import 'package:fetch_quest/generator.dart';

List<ScalarEncodingRisk> review(FetchQuestProject project) {
  final risks = <ScalarEncodingRisk>[];
  project.validate(onScalarRisk: risks.add);
  return risks;
}
```

For a project loaded from a manifest, pair `project.scalarMappingPath`
with `project.scalarMappingLocation(risk.scalar)` to locate the YAML key.
The method returns a record with one-based `line` and `column`, or null
if the project has no mapping for that name.

### Group findings by scalar

Use `--group-scalars` to run the audit and see one warning per affected
mapping. Each warning gives the number of positions, the first three paths
at most, and a guard suggestion with the mapping file to edit. The total
still counts all positions. To see every finding, replace `--group-scalars`
with `--audit-scalars`. Either view works with `--fail-on-scalar-risk` and
with both manifest and direct inputs.

```sh
dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --group-scalars
dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --group-scalars --fail-on-scalar-risk --json
```

### JSON validation report

Add `--json` to `validate` to write one JSON object to stdout. This flag
alone skips the scalar audit. For example, running `--json --audit-scalars`
on the batch update with the guard disabled produces the following report,
shown here with indentation.

```json
{
  "version": 1,
  "status": "valid",
  "summary": {"operationCount": 1, "fragmentCount": 0, "documentCount": 1},
  "metadataWarnings": [],
  "scalarAudit": {
    "mappingFile": "example/patch/scalars.yaml",
    "riskCount": 1,
    "findings": [
      {
        "scalar": "SeatCount",
        "file": "example/patch/scalars.yaml",
        "line": 2,
        "column": 3,
        "operation": "UpdateShows",
        "variable": "shows",
        "path": "UpdateShows.$shows[].capacity"
      }
    ]
  }
}
```

Check the integer `version` before reading the report. Version 1 always
includes the five top-level fields above. Readers should ignore unknown
fields. The `status` string determines the exit code.

| Status | Exit | Meaning |
| --- | --- | --- |
| `valid` | 0 | Validation passed. An advisory audit can still report risks. |
| `scalarRisk` | 1 | Validation passed and `--fail-on-scalar-risk` found at least one risk. |
| `invalid` | 1 | The configuration, schema, mapping or documents failed validation. |
| `inputError` | 1 | A filesystem error prevented validation. |

`summary` contains integer counts of operations, named fragments and
distinct document files. Both `summary` and `scalarAudit` are null for
`invalid` and `inputError`. These statuses include a [validation error](validation.md)
with a stable code and optional location. The `metadataWarnings` array holds strings
about missing introspection metadata, including warnings issued before a
later error. Their wording can change. They never change the exit code.

`scalarAudit` is null when skipped. A completed audit always has an integer
`riskCount` and a `mappingFile` label, or null when no label is available.
Package-relative paths use forward slashes. For absolute paths the label
contains only the filename. A completed audit also has one of the following
arrays, empty for zero risks.

- `findings` lists all positions in audit order. Each entry identifies the
  scalar, operation, variable and input path. The variable name omits the
  `$` prefix.
- With `--group-scalars`, `groups` lists scalars in order of first finding.
  Each object has a `scalar` string, an integer `count`, a `suggestion`
  object equal to `{"rejectNullEncoding": true}` and an `examples` array.
  The first three positions for that scalar, or fewer if applicable, each
  have the same `operation`, `variable` and `path` fields as a finding.

Starting in 0.0.24, a grouped `scalarAudit` includes
`"mappingFileIsRelative": true` when a relative path identifies a file
at the package root. This lets consumers distinguish `scalars.yaml` from
an absolute path shortened to the same filename. A label with a directory
already identifies a package-relative path. Treat a bare filename without
the marker as ambiguous when combining reports.

Starting in 0.0.21, both findings and groups can include `file`, `line`
and `column` for the scalar key in the mapping YAML. Line and column
start at 1. In the example, `path` identifies the affected input in each
list item. The coordinates point to `SeatCount` on line 2 of
[`scalars.yaml`](../example/patch/scalars.yaml), where you can enable
`rejectNullEncoding`. The [GitHub Actions example](scalar-annotations.md) turns
each group into one annotation and lists up to three affected inputs.
Keep coordinates out of a baseline so moving a key leaves the diff empty.

For large schemas, use groups when you only need totals and sample paths.
Detailed JSON retains each finding until validation succeeds, then encodes
the report in UTF-8 chunks. Consumers still receive a single JSON object.

Reports include file paths and GraphQL names. JSON mode omits source text,
literal values, codec details and raw error messages. Run without `--json`
locally for detailed diagnostics. Help and command-line usage errors remain
plain text. Usage errors exit with status 64.

### Compare scalar findings in CI

Use the grouped summary for review. A fourth field can move while the count
and all three examples stay the same. To catch that change during a migration,
compare **every finding** with a reviewed baseline.

For several manifests, [keep a baseline per manifest](scalar-annotations.md#keep-a-baseline-per-manifest)
and merge the grouped reports once for GitHub Actions. A position shared by
two manifests belongs in both baselines even when it appears in one warning.

Copy [scalar_baseline.dart](../example/scalar_baseline.dart) to
`tool/scalar_baseline.dart` in your project. Run this Bash step from the
package root with your manifest. On the first run, leave off the `diff` line.

```bash
set -eo pipefail
config=lib/books/api.fetch_quest.yaml
dart run fetch_quest validate --config "$config" --json --audit-scalars |
  dart run tool/scalar_baseline.dart > .dart_tool/scalar-risks.txt
dart run fetch_quest validate --config "$config" --group-scalars
diff -u scalar-risks.txt .dart_tool/scalar-risks.txt
```

Review the rows, copy `.dart_tool/scalar-risks.txt` to `scalar-risks.txt`
and commit that baseline alongside the script. Keep the baseline and CI logs
private if GraphQL names are sensitive. The script sorts by the full path
(including the operation and variable) and scalar name. It stores no request
values, source text, codec details or file paths. A field move looks like this.

```diff
-Find.$slots[].sent Timestamp
+Find.$slots[].received Timestamp
```

With `pipefail`, a failed validation or conversion stops the step before the
comparison. The script also rejects unsupported versions, skipped or grouped
audits, and inconsistent counts. Only a successful detailed audit with zero
findings produces a valid empty baseline.

The diff fails CI on both additions and removals. Enabling
`rejectNullEncoding` removes every row for that mapping. Review those
deletions and update the baseline in the same change. Once the baseline is
empty, use `--fail-on-scalar-risk` and keep the separate `generate --check`
step to catch stale code.

## Strict dates and times

For schedules with calendar dates and 24-hour times, use the optional codecs in
`package:fetch_quest/temporal.dart`. Map them explicitly in
[`scalars.yaml`](../example/temporal/scalars.yaml) when your server uses these
formats. The scalar names can match your schema.

| Wire format | Dart type | Decode / encode |
| --- | --- | --- |
| `YYYY-MM-DD`, Gregorian years 0001–9999 | `DateTime` at midnight UTC | `readDate` / `writeDate` |
| `HH:mm`, 00:00–23:59 | `Duration` in whole minutes since midnight | `readTime` / `writeTime` |

UTC midnight stores the calendar fields consistently across time zones.
Keep the date in UTC when displaying those fields. Neither scalar includes a
time zone or offset. Use your own codec for a timestamp or a clock with seconds.

```dart
import 'package:fetch_quest/temporal.dart';

final day = readDate('2040-02-29');
final after = readTime('09:00');
```

Validate the original text before constructing Dart values. For example,
`readDate('2041-02-29')` and `readTime('25:61')` throw `FormatException`.
Once a Dart constructor has normalized an invalid date or time, the encoder
cannot recover the original input. The encoders throw `ArgumentError` for
unrepresentable values, including local dates and fractional minutes.

Run the [offline timetable](../example/temporal/schedule.dart) from the
repository root to see a valid departure, a rejected filter and a failed
subscription update.

```sh
dart run example/temporal/schedule.dart
dart run fetch_quest generate --schema example/temporal/schema.graphqls --scalars example/temporal/scalars.yaml --output example/temporal/schedule.g.dart --check example/temporal/schedule.graphql
```

The client wraps codec failures in `GraphQLProtocolException`. Invalid
variables fail at `GraphQLRequestStage.beforeSend` before any request is sent.
A decoding failure at `GraphQLRequestStage.response` retains the envelope in
`rawResult`. A query fails its future, and a subscription emits an error and
ends. Avoid logging the raw response because it may contain private data.

## Check a custom time codec

If the server specifies a minute-precision 24-hour string and your app
already has a permissive codec, add both checks to that scalar's mapping
and regenerate. Other time formats remain opt-in application decisions.

```yaml
scalars:
  LocalTime:
    type: ClockTime
    import: models.dart
    fromJsonFunctionName: readClock
    toJsonFunctionName: writeClock
    wireFormat: HH:mm
    rejectNullEncoding: true
```

`wireFormat` checks non-null JSON values before calling `readClock` and
after calling `writeClock`. It accepts `00:00` through `23:59`. A value
like `09:60` fails with a minute-range diagnostic, even if your codec would
normalize it. In Dart use `wireFormat: ScalarWireFormat.hourMinute`.
`rejectNullEncoding` separately catches a supplied value encoded as null.
Omitting a variable and sending an explicit null still bypass both checks.

For a response failure inspect `ResponseDecodingException.fieldPath` and
`scalar`. For a request failure inspect `ScalarEncodingException.path`.
The public messages distinguish malformed strings and invalid clock
fields without printing the supplied value. Only your model knows whether
it lost precision before serialization. Use an adapter to check those
fields before conversion.

## Keep your calendar models

When a UI already uses a calendar type, use `DateAdapter<T>` or
`TimeAdapter<T>` from `package:fetch_quest/temporal.dart` in the codec library.
Keep the same model types and top-level codec names in your scalar mapping.
The [timetable example](../example/temporal/models.dart) exposes the adapter
methods as functions. Its [mapping](../example/temporal/models.yaml) works in
the CLI and build_runner.

```dart
final _time = TimeAdapter<ClockTime>(
  fromParts: ClockTime.new,
  toParts: (value) => (hour: value.hour, minute: value.minute),
);

final readClock = _time.read;
final writeClock = _time.write;
```

Decoding checks the wire value before constructing your model. Encoding
checks the fields independently. For example, `ClockTime(1, -1)` is invalid
even though a `Duration` would turn it into 59 minutes.

A day selected in local time can fall on a different day in UTC. For a
date-only field, return the original year, month and day from `toParts`.
The adapter uses those fields directly. It cannot detect an invalid date
that a constructor already normalized. If your model accepts raw integers,
pass those fields to the adapter before constructing a `DateTime`.

```sh
dart run fetch_quest generate --schema example/temporal/schema.graphqls --scalars example/temporal/models.yaml --output example/temporal/models.g.dart --check example/temporal/schedule.graphql
dart run example/temporal/adapted.dart
```

### Patch a nullable time

Run `dart run example/temporal/reminder.dart` from the repository root.
The [offline example](../example/temporal/reminder.dart) updates a saved
reminder through `UpdateReminder(patch: ReminderPatch(...))`.

| `ReminderPatch` argument | Wire patch | Effect |
| --- | --- | --- |
| Omitted | `{}` | Keep the saved time. |
| `time: Optional.value(null)` | `{"time":null}` | Turn off the reminder. |
| `time: Optional.value(ClockTime(9, 5))` | `{"time":"09:05"}` | Save 09:05. |
| `time: Optional.value(ClockTime(8, 60))` | No request | Reject the invalid minute. |

[`TimeAdapter<ClockTime>`](../example/temporal/models.dart) checks the hour
and minute. Its writer returns a non-null `String` or throws `ArgumentError`.
For an invalid minute, `ScalarEncodingException` retains that error as its
`cause` and identifies `UpdateReminder.$patch.time`.

The [mapping](../example/temporal/models.yaml) also sets
`rejectNullEncoding: true`. If a replacement writer returns null for a
non-null input, this guard blocks the clear and the encoding exception's
`cause` is null. The [seat converter](../example/patch/seats.dart) shows
that case. The guard cannot detect a writer that returns the string
`"08:60"`.

Check cached data before switching readers. Even `09:05:00` fails the
strict `HH:mm` decoder. Refresh stale entries or migrate them under an
explicit precision policy. Never turn a failed read into a clear.

## Choosing the Dart type

Use a single public, non-nullable Dart type name. Fetch Quest handles lists and nullability. An `[Instant]!` result becomes `List<DateTime?>`. For an optional `Instant` input, omission leaves the JSON key out and `Optional.value(null)` sends an explicit null. Neither calls the encoder.

The generator looks up `DateTime`, `Duration`, `BigInt`, `Uri`, `Object`, `String`, `bool`, `int`, `double` and `num` in `dart:core`. For other types, declare or export the type in your codec library, or specify the library with `typeImport`. For example, a base64 codec can use this mapping.

```yaml
scalars:
  Bytes:
    type: Uint8List
    typeImport: dart:typed_data
    import: codecs.dart
    fromJsonFunctionName: readBytes
    toJsonFunctionName: writeBytes
```

The decoder takes a non-null JSON value and returns the mapped type. Its argument can be specific, such as `String` or `int`. The encoder takes the mapped type and returns JSON-compatible data. Unmapped custom scalars keep their JSON-compatible `Object` or `Object?` representation.

## Comparing values

Generated results, inputs and operations compare a custom scalar with the `==` of its Dart type. Types such as `DateTime` and `Uri` already define it. Lists and maps, including `Uint8List`, compare by their contents. Your own class needs `==` and `hashCode`. Without them, two results decoded from the same response are not equal.

An operation compares Dart inputs before serialization. Two timestamps on
the same calendar day can encode to the same date and still compare unequal.
The [timetable models](../example/temporal/models.dart) keep timestamp equality.
For cache lookups, the [timetable example](../example/temporal/adapted.dart)
uses the date and minute sent to the server plus the signed-in account.
A query restored at midnight then finds the original departure.

```dart
typedef DepartureKey = ({String accountId, String day, String after});

DepartureKey departureKey(String accountId, NextDeparture query) => (
  accountId: accountId,
  day: writeDay(query.day),
  after: writeClock(query.after),
);
```

Use the same account ID for the request and its cache entry. Clear that
account's entries when the session ends.

If the class wraps decoded JSON, use `deepEquals` and `deepHash`.

```dart
import 'package:fetch_quest/fetch_quest.dart';

final class Metadata {
  const Metadata(this.json);

  final Map<String, Object?> json;

  @override
  bool operator ==(Object other) =>
      other is Metadata && deepEquals(json, other.json);

  @override
  int get hashCode => deepHash(json);
}
```

An extension type over a map or a list compares by its contents without any extra code.

## Dart API

Pass the same `scalars` map to `generate`, `generateSources`, `validate` or `validateSources`.

```dart
import 'package:fetch_quest/generator.dart';

final source = generate(
  schema: 'scalar Instant type Query { now: Instant! }',
  document: 'query Clock { now }',
  scalars: const {
    'Instant': ScalarMapping(
      type: 'DateTime',
      import: 'codecs.dart',
      fromJsonFunctionName: 'readInstant',
      toJsonFunctionName: 'writeInstant',
    ),
  },
);
```

Validation checks scalar names against the schema and checks the syntax of names and import paths. Built-in GraphQL types cannot be remapped. Run `dart analyze` on the generated library to check that imported declarations exist and the referenced functions have compatible signatures.
