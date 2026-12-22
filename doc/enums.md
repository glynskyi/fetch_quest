# Enum values from a newer server

Suppose an installed app knows two possible values of `Availability`. Later, the server adds `ON_HOLD`. How should the client handle that response?

## Strict decoding

The default `--unknown-enums reject` generates a regular Dart enum. A generated decoder throws `FormatException` for an unrecognized member. When you call `execute` or `subscribe`, the client wraps the failure in `GraphQLProtocolException`. Choose this policy when the app needs an explicit branch for every possible value.

## Preserving the wire value

Run the [catalog example](../example/catalog.dart) from the repository root. Its mock server returns `ON_HOLD`, a value absent from the bundled schema.

```sh
dart run fetch_quest generate --schema example/catalog.graphqls --unknown-enums preserve --output example/catalog.g.dart example/catalog.graphql
dart run example/catalog.dart
```

The same flag belongs in your `generate --check` command. In the Dart generator API, pass `unknownEnums: UnknownEnumPolicy.preserve` to `generate` or `generateSources`.

For this schema the generated library exposes a sealed `Availability` with two concrete cases. `AvailabilityKnown` is a Dart enum. `AvailabilityUnknown` holds the new string. A nullable field can also be null.

```dart
String describe(Availability? state) => switch (state) {
  AvailabilityKnown.ON_SHELF => 'On shelf',
  AvailabilityKnown.CHECKED_OUT => 'Checked out',
  AvailabilityUnknown(:final value) => 'New status: $value',
  null => 'No status',
};
```

Both cases expose `value` and `isKnown`. Unknown instances compare by their exact string within the same generated type. Passing the decoded object back through a generated variable or input serializes that spelling, including inside lists. Check that the destination accepts it before reusing a value across services.

## Enum behavior

Both enum policies generate `toJson()` for use outside generated inputs. For example, `jsonEncode({'status': Availability.ON_SHELF})` writes `{"status":"ON_SHELF"}`. A preserved unknown value also writes its original wire spelling.

- Use `Availability.ON_SHELF` for a known constant. `Availability.values` lists only the known members.
- The policy applies to all enums generated in one library, including inputs. Switches need a fallback or an explicit unknown case. Code requiring Dart's `Enum` API should first narrow to `AvailabilityKnown`.
- Both policies reject unknown literals in an operation against the local schema. The preserve option accepts only strings that can name an enum member. It rejects malformed names, reserved introspection names, `true`, `false` and `null`.
- Names in these examples assume no naming collisions. The generator assigns numeric suffixes when necessary.
