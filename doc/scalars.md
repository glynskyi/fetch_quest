# Custom scalars

A schema can declare `scalar Instant` and return `Instant!` as an ISO 8601 string. To work with `DateTime` in generated Dart, add two public top-level functions to `lib/codecs.dart`.

```dart
DateTime readInstant(String text) => DateTime.parse(text);
String writeInstant(DateTime value) => value.toUtc().toIso8601String();
```

Save the mapping in `scalars.yaml`. The file contains a single `scalars` block. Use only the keys shown here and the optional `typeImport` key.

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

An operation compares its Dart inputs before serialization. Two `DateTime` values
on the same calendar day can encode to the same date but compare unequal if
the times differ. For a day-only model, compare and hash the same calendar
fields you send. The [timetable models](../example/temporal/models.dart) use
one record for both equality and encoding.

The [timetable example](../example/temporal/adapted.dart) looks up a cached
departure using a query restored from text. The original local time and the
restored UTC midnight have the same calendar fields. The cache key includes
the signed-in account because operation equality only sees the inputs.

```dart
typedef DepartureKey = ({String accountId, NextDeparture query});
final departures = <DepartureKey, NextDepartureData>{};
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
