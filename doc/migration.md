# Moving one operation from graphql_codegen

Start with a named query that selects concrete object fields, then compare the old and new requests. Keep the existing generator and client in place for other operations while you migrate.

## Reuse the GraphQL source

Use the local SDL and operation files you already maintain for [graphql_codegen](https://pub.dev/packages/graphql_codegen). Choose an operation such as `GetBook` from the [example](../example/books.graphql). Supply every fragment it uses, including transitive dependencies. Pass the schema separately.

```sh
flutter pub add fetch_quest
dart run fetch_quest validate --schema example/schema.graphql example/books.graphql
dart run fetch_quest generate --schema example/schema.graphql --output lib/books.fetch.dart example/books.graphql
```

The example paths assume the sample files are in your project. Use a fresh output filename. Existing `.graphql.dart` files belong to the previous generator. Exclude migrated operations from that builder once other imports stop using them.

## Replace the call site

A typical call using the generated `graphql` integration might look like this.

```dart
final result = await oldClient.query$GetBook(
  Options$Query$GetBook(variables: Variables$Query$GetBook(id: '42')),
);
final label = result.parsedData?.book?.label;
```

With Fetch Quest, import the generated library and `package:fetch_quest/fetch_quest.dart`. Create a client with your endpoint and required headers. Close it when its owner is disposed.

```dart
final client = GraphQLClient.http(endpoint);
try {
  final result = await client.execute(const GetBook(id: '42'));
  final label = result.data?.book?.label;
  for (final error in result.errors) {
    print(error.message);
  }
  print(label);
} finally {
  client.close();
}
```

A field alias like `label: title` appears as `label` in the model. Named fragments contribute fields to each response model. They do not generate standalone fragment interfaces.

## Check behavior before switching traffic

- Compare operation names, response keys, server defaults and JSON variables. Use `Optional.value(null)` for explicit null and omit keys that should use defaults.
- Test partial responses, authorization headers and transport failures. GraphQL errors arrive on the result, while transport and protocol failures throw exceptions.
- Copy your scalar conversion settings into a [mapping file](scalars.md). Run generation with `--scalars scalars.yaml`, then analyze the result with your existing codecs. Test nullable values and lists in both directions.
- For interfaces and unions, inspect the generated `__typename` selection. Compare concrete cases and test an unfamiliar type name. A field guarded by `@include` or `@skip` can be nullable in Dart even when required by the schema.
- Configure a [subscription transport](subscriptions.md) separately from HTTP. Check your server's subprotocol, how it expects authentication and whether your app depends on reconnect or shared connections.
- Keep existing code for normalized caching, Flutter hooks and pagination helpers until you have replacements. See the [support table](../README.md#supported-features).
- Add `--check` to the generation command in CI. Remove previous dependencies and build configuration only after the remaining app no longer uses them.

## Upgrade from Fetch Quest 0.0.1

Pin `fetch_quest: ^0.0.2` and run `flutter pub get`. Regenerate and analyze your library. Flutter 3.50.0 and Dart 3.14.0 are the minimum versions. The validator now checks interface contracts and schema extensions even for types outside your operations. Repair invalid SDL before regenerating. Existing raw and typed HTTP calls keep their signatures.
