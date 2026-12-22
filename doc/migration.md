# One GraphQL operation in two Dart clients

This example compares the generated API for the same named query in graphql_codegen and Fetch Quest.

## Reuse the GraphQL source

Use the local SDL and operation files you already maintain for [graphql_codegen](https://pub.dev/packages/graphql_codegen). Choose an operation such as `GetBook` from the [example](../example/books.graphql). Supply every fragment it uses, including transitive dependencies. Pass the schema separately.

```sh
flutter pub add fetch_quest
dart run fetch_quest validate --schema example/schema.graphql example/books.graphql
dart run fetch_quest generate --schema example/schema.graphql --output lib/books.fetch.dart example/books.graphql
```

The paths above refer to the sample files in this repository. The generated library is written to `lib/books.fetch.dart`.

## Compare the call sites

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

## Verify a larger project

1. Group documents that share a schema in one [manifest](build_runner.md). Add the [scalar codecs](scalars.md) and choose how to handle [unknown enum values](enums.md). Keep independent endpoints in separate libraries.
2. Generate alongside the existing library and import each with a prefix. Compare the actual variables sent for each mutation, including omitted fields, explicit nulls, zero and empty lists. Use `Optional.ifNotNull` only where the existing input treats null as omission.
3. Replay saved test fixtures through each decoder. Check fragment mappers, nullable lists and every union branch. Decide per operation whether to consume partial data or use `dataOrThrow`.
4. Exercise [authentication and timeouts](http.md) with a mock HTTP client. Verify [subscription](subscriptions.md) cancellation and reconnects on a loopback server. Check refreshed credentials and terminal errors.
5. Remove the old builder and generated files once the call sites are switched. Run a full build, then `dart run build_runner build --only-check`, analysis and the application tests. Verify the CLI produces the same output with `dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check` using your manifest path.
