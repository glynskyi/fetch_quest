# Custom scalars

A schema can declare `scalar Instant` and return `Instant!` as an ISO 8601 string. To work with `DateTime` in generated Dart, add two public top-level functions to `lib/codecs.dart`.

```dart
DateTime readInstant(String text) => DateTime.parse(text);
String writeInstant(DateTime value) => value.toUtc().toIso8601String();
```

Save the mapping in `scalars.yaml`. When migrating from graphql_codegen, copy the `scalars` block into its own file. Use only the keys shown here and the optional `typeImport` key.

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
