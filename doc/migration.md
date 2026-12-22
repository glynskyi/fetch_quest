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

A field alias like `label: title` appears as `label` in the model. When two operations share a fragment, generate them together and change the mapper parameter to the [fragment interface](fragments.md), for example `FragmentBookSummary`. Keep operation-specific fields on the concrete result type.

## Check behavior before switching traffic

- Compare operation names, response keys, server defaults and JSON variables. Use `Optional.value(null)` for explicit null and omit keys that should use defaults.
- Test partial responses, authorization headers and transport failures. GraphQL errors arrive on the result, while transport and protocol failures throw exceptions.
- Copy your scalar conversion settings into a [mapping file](scalars.md). Run generation with `--scalars scalars.yaml`, then analyze the result with your existing codecs. Test nullable values and lists in both directions.
- For interfaces and unions, inspect the generated `__typename` selection. Compare concrete cases and test an unfamiliar type name. A field guarded by `@include` or `@skip` can be nullable in Dart even when required by the schema.
- Configure a [subscription transport](subscriptions.md) separately from HTTP. Check your server's subprotocol, how it expects authentication and whether your app depends on reconnect or shared connections.
- Keep existing code for normalized caching, Flutter hooks and pagination helpers until you have replacements. See the [support table](../README.md#supported-features).
- Add `--check` to the generation command in CI. Remove previous dependencies and build configuration only after the remaining app no longer uses them.

## Upgrade to Fetch Quest 0.0.4

Set `fetch_quest: ^0.0.4`, run `flutter pub get` and check generated files with your usual `--check` command. The new options are opt-in. The minimum versions remain Flutter 3.50.0 and Dart 3.14.

- If your current client refreshes a token for each request, pass that lookup through [`requestHeaders`](http.md). Keep your existing sign-in provider and error policy.
- For a timed operation, the HTTP client uses `send` with an abort signal. If your injected client overrides only `post`, move its custom behavior to `send` before enabling timeouts. Avoid adding automatic retries for edits.
- To check a quiet socket, pass `pingInterval` on native platforms only. To recover the retry budget after a stable connection, pass `resetRetriesAfter` along with `reconnectDelays`. See [long-running subscriptions](subscriptions.md#long-running-subscriptions) for the timing rules.

## Upgrade to Fetch Quest 0.0.3

Set `fetch_quest: ^0.0.3` and run `flutter pub get`. Flutter 3.50.0 and Dart 3.14.0 remain the minimum versions. Regenerate and analyze your operations. The new fragment interfaces can affect names where declarations collide.

- If your local schema uses `@deprecated(reason: null)`, remove the argument or use a string. Check built-in directive locations, unique use and the required URL string for `@specifiedBy`.
- With the default enum setting, old code can keep using Dart enums. To handle new server values, switch to [preserve mode](enums.md), regenerate and add a branch for each unknown type.
- Pass `upgradeHeaders` only on native platforms. A finite `reconnectDelays` list opts in to reconnects. If your existing connection manager already retries, use one retry policy to avoid duplicate subscriptions.
- If an existing transport emits `errors: null`, [normalize it in your bridge](subscriptions.md#custom-transports). The client expects a nonempty list whenever the key is present.

When coming from 0.0.1, also review the interface and extension checks introduced in 0.0.2. Existing raw and typed HTTP calls keep their signatures.
