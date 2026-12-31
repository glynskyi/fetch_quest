# Migrate one GraphQL operation at a time

Keep the existing repository methods while you move individual requests to Fetch Quest. Try the [offline example](../example/migration.dart) from this checkout after `flutter pub get`.

```sh
dart run example/migration.dart
dart test test/migration_test.dart
```

The example uses [generated Books operations](../example/books.g.dart) with a mock HTTP server. A callback prints the old client's arguments and returns success. In your app, pass the existing repository method as `legacyPublish` and keep its error handling. The example runs without installing a second GraphQL client or running two generators.

## Preview a graphql_codegen configuration

From a Fetch Quest checkout after `flutter pub get`, point the optional
[preview](../example/migration_plan.dart) at the app's local `build.yaml`.

```sh
dart run example/migration_plan.dart /path/to/app/build.yaml
```

The command reads that file and prints a draft manifest with review notes.
It writes no files and makes no network requests. It uses predefined paths to
avoid echoing private directory names, hook values or YAML diagnostics.
For the Books configuration [below](#run-both-generators-in-one-build), the
draft includes these settings.

```yaml
schema: lib/books/schema.graphql
operations: ['lib/books/*.graphql']
```

Verify the schema filename and compare the matched documents with
`generate_for`. The preview assumes a conventional `schema.graphql` and uses
`lib/graphql/` as a placeholder for custom directories. It handles a single
`$default` target with an explicit `graphql_codegen` builder, its default
asset pattern or simple `.graphql` and `.gql` globs. Global overrides, scoped
builders, extra targets and unrecognized options require manual setup.

Port [scalar conversion hooks](scalars.md) separately. An [unknown enum
policy](enums.md) cannot reproduce custom enum converters. Review generated
client helpers, Flutter widgets, cache keys and type names at their call
sites. Once reviewed, save the draft as `lib/api.fetch_quest.yaml` in the
app and run `dart run fetch_quest validate --config lib/api.fetch_quest.yaml`.

## Move the preview first

Construct `Books(client, legacyPublish: oldBooks.publish)`. Fetch Quest now runs `GetBook`, and the old client still handles `EditBook`. The preview uses `result.mapData((data) => data.book?.label)`. When the server reports a subtitle error for book 41, the preview shows the title and a warning. The mapped result keeps the errors, extensions and HTTP status. Check `errors` even if the title is null.

## Switch the edit

Change the constructor call to `Books(client)`. The caller still uses `books.publish(id, clearSubtitle: ...)`. The example prints the variables sent for two different edits.

| Book | Subtitle argument | Patch sent | Outcome |
| --- | --- | --- | --- |
| 42 | `Optional.value(null)` | `{"subtitle":null,"status":"PUBLISHED"}` | Clear the subtitle and confirm publication. |
| 43 | `Optional.absent()` | `{"status":"PUBLISHED"}` | Leave the subtitle alone. A subtitle error prevents confirmation. |

If the old call used `parsedDataOrThrow`, review its failure handler when switching to `result.dataOrThrow`. The new getter throws `GraphQLResponseException` for null data or any GraphQL error, even when the response includes a published book. The original result is available as `error.result`. On success, check the returned ID, status and requested changes.

Handle `GraphQLTransportException` and `GraphQLProtocolException` separately. As the [mutation example](../example/mutation_outcome.dart) shows, a lost or unreadable reply can follow a successful write. Send each edit through one client and check the server state before retrying.

## Reuse the GraphQL source

Use the local SDL and operation files you already maintain for [graphql_codegen](https://pub.dev/packages/graphql_codegen). Choose an operation such as `GetBook` from the [example](../example/books.graphql). Supply every fragment it uses, including transitive dependencies. Pass the schema separately.

```sh
flutter pub add fetch_quest
dart run fetch_quest validate --schema example/schema.graphql example/books.graphql
dart run fetch_quest generate --schema example/schema.graphql --output lib/books.fetch.dart example/books.graphql
```

Run these commands in the consuming app, substituting your own paths for the sample files. Choose a separate output such as `lib/books.fetch.dart` so the existing generated library stays intact.

## Run both generators in one build

The [coexistence test](https://github.com/glynskyi/fetch_quest/blob/main/tool/check_coexistence.dart) runs both builders
against the same schema and operations in a temporary project. Run it from
the Fetch Quest repository root with `dart run tool/check_coexistence.dart`.
It downloads the development dependencies, builds both libraries, checks
the generated files, analyzes them and runs two offline tests.

For the same layout in an app, place [schema.graphql](../example/schema.graphql)
and [books.graphql](../example/books.graphql) under `lib/books/`.
Keep your existing GraphQL dependencies and add the [Fetch Quest builder](build_runner.md).
The test uses `graphql_codegen` 3.0.2 with `build_runner` 2.16.2+1 because
that generator requires `build` 4. If your other builders require a different
version of `build`, use the standalone Fetch Quest CLI instead.

Save this manifest as `lib/api.fetch_quest.yaml`.

```yaml
schema: lib/books/schema.graphql
operations: ['lib/books/books.graphql']
```

In `build.yaml`, give each builder the inputs it expects. Merge the settings
into the existing target and retain any other documents and scalar mappings
your app needs.

```yaml
targets:
  $default:
    builders:
      graphql_codegen:
        generate_for: ['lib/books/*.graphql']
        options:
          assetsPath: 'lib/books/*.graphql'
      fetch_quest_builder:
        generate_for: ['lib/api.fetch_quest.yaml']
```

After `dart run build_runner build`, import the libraries with prefixes.
For example, in a Dart file under `lib/` you can compare query variables.

```dart
import 'api.fetch_quest.dart' as fq;
import 'books/books.graphql.dart' as legacy;

void main() {
  final before = legacy.Variables$Query$GetBook(id: '42').toJson();
  const query = fq.GetBook(id: '42');
  assert(query.variables['id'] == before['id']);
}
```

The test also decodes a legacy query response with Fetch Quest and compares
the complete mutation variables for omitted inputs, explicit nulls and
empty lists. It never submits a mutation to a server.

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
  final preview = result.mapData((data) => data.book?.label);
  print(preview.data ?? 'No preview');
  if (preview.errors.isNotEmpty) print('Some details are unavailable.');
} finally {
  client.close();
}
```

A field alias like `label: title` appears as `label` in the model. When two operations share a fragment, generate them together and change the mapper parameter to the [fragment interface](fragments.md), for example `FragmentBookSummary`. Keep operation-specific fields on the concrete result type.

Results, inputs and operations [compare by their contents](../README.md#compare-results-and-operations), as they do with graphql_codegen, so `distinct`, tests and state libraries that rely on `==` keep working. Fetch Quest does not generate `copyWith`. Call the constructor instead.

## Verify a larger project

1. Group documents that share a schema in one [manifest](build_runner.md). Add the [scalar codecs](scalars.md) and choose how to handle [unknown enum values](enums.md). Keep independent endpoints in separate libraries.
2. Generate alongside the existing library and import each with a prefix. Compare the actual variables sent for each mutation, including omitted fields, explicit nulls, zero and empty lists. Use `Optional.ifNotNull` only where the existing input treats null as omission.
3. Replay saved test fixtures through each decoder. Check fragment mappers, nullable lists and every union branch. Decide per operation whether to consume partial data or use `dataOrThrow`.
4. Exercise [authentication and timeouts](http.md) with a mock HTTP client. Verify [subscription](subscriptions.md) cancellation and reconnects on a loopback server. Check refreshed credentials and terminal errors.
5. Remove the old builder and generated files once the call sites are switched. Run a full build, then `dart run build_runner build --only-check`, analysis and the application tests. Verify the CLI produces the same output with `dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check` using your manifest path.
