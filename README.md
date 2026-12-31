<img src="https://raw.githubusercontent.com/glynskyi/fetch_quest/main/doc/brand/fetch-quest.webp" alt="Fetch Quest retriever carrying a violet gem" width="116" align="right">

# Fetch Quest

Fetch Quest is a typed GraphQL client and schema-first code generator for Flutter. It checks your `.graphql` or `.gql` operations against a local schema and generates type-safe Dart models for just the fields you select. Requires Flutter 3.50.0 and Dart 3.14 or later.

The [quickstart](#quickstart) query requires an ID, so Dart checks that you pass `id` to `GetBook`. The alias `label: title` gives you a `label` field you can read without parsing JSON.

```graphql
query GetBook($id: ID!) {
  book(id: $id) {
    label: title
    authors { name }
  }
}
```

```dart
final result = await client.execute(const GetBook(id: '42'));
print(result.data?.book?.label);
```

Run codegen without build_runner using the standalone CLI, or add the optional [fetch_quest_builder](https://pub.dev/packages/fetch_quest_builder) for [watch mode](#generate-with-build_runner). Both workflows can share one YAML file. The CLI also accepts file paths directly.

- **Validate in CI.** [Audit nullable scalar inputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#audit-nullable-inputs) to catch accidental clears. Check operations and shared [fragments](#share-a-fragment-across-operations) against local SDL or an [introspection JSON snapshot](#import-a-schema) with the [validator](#validation-and-generation). Use `generate --check` to catch stale Dart files.
- **Choose one input.** Generate a sealed Dart class for each [OneOf input](#oneof-inputs) you use. Pass a book ID or ISBN with a named constructor.
- **Model API types.** Map [custom scalars](#custom-scalars) to Dart types such as `DateTime` with a scalar codec. Switch over [unions and interfaces](#interfaces-unions-and-conditional-fields) with sealed classes. Opt in to [preserving unknown enum values](https://github.com/glynskyi/fetch_quest/blob/main/doc/enums.md) when the server adds new cases.
- **Run queries and mutations.** Set [HTTP headers and timeouts](#http-errors-and-raw-documents) for authenticated requests. Read [partial data and errors](#partial-data) together. For a patch mutation, [omit an input or send an explicit null](#mutations-and-optional-inputs).
- **Reuse a normalized cache.** [Connect an existing store](#reuse-a-normalized-cache) from `graphql` or Ferry and read updated entities after a mutation. Find operations that use deprecated keys, review custom scalar IDs and add cache keys during code generation.
- **Refresh a query on demand.** Pass a Dart stream to [`watchQuery`](#refresh-a-query-on-events) to refetch after a notification, a button tap or a [GitHub Server-Sent Event](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md#refresh-a-pull-request-when-an-event-arrives). A burst of signals during a request queues one more read. Add `.distinct()` to skip results that have not changed.
- **Receive real-time updates.** Listen to [WebSocket subscriptions](#subscriptions) as typed Dart streams. The transport uses `graphql-transport-ws` and can [reconnect and resubscribe](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#reconcile-after-reconnecting) after a disconnect. You can also [adapt an existing streaming client](https://github.com/glynskyi/fetch_quest/blob/main/example/adapter.dart) with a callback.

See the [supported features](#supported-features) or [run Fetch Quest alongside graphql_codegen](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#run-both-generators-in-one-build) to migrate one operation at a time.

## Offline example

From the repository root, run a [query and mutation](https://github.com/glynskyi/fetch_quest/blob/main/example/example.dart) against a mock HTTP client. The [schema](https://github.com/glynskyi/fetch_quest/blob/main/example/schema.graphql), [operations](https://github.com/glynskyi/fetch_quest/blob/main/example/books.graphql) and [generated library](https://github.com/glynskyi/fetch_quest/blob/main/example/books.g.dart) are included.

```sh
flutter pub get
dart run example/example.dart
```

Both operations use the same `BookSummary` fragment. The query reads the draft and the mutation publishes it.

```text
A Small Planet (DRAFT) by Ada Green
A Small Planet (PUBLISHED)
```

To try streaming without a server, run `dart run example/catalog.dart`. The [mock subscription transport](https://github.com/glynskyi/fetch_quest/blob/main/example/catalog.dart) sends a book update with an unknown enum value. The client prints `New status: ON_HOLD`.

To try an incremental migration, run `dart run example/migration.dart`. The [example](https://github.com/glynskyi/fetch_quest/blob/main/example/migration.dart) moves the book preview first and keeps edits on a callback that stands in for the existing client. Then it switches the edit to Fetch Quest. Each edit goes through one client.

## GitHub GraphQL example

Run `dart run example/github/public.dart` from the repository root with an authenticated GitHub CLI. The [example](https://github.com/glynskyi/fetch_quest/blob/main/example/github/public.dart) reads two public repositories, then decodes an issue and a pull request from the same GraphQL union. Follow the [GitHub schema guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md) to regenerate the client from GitHub's full public SDL.

## Live Flutter example

[Framecast](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) uses the public AniList GraphQL API. Browse anime and manga, select a poster to chart its audience scores, then open **Query** to see the generated document and variables. The chart in the inspector shows how many activities matched each GraphQL union type. No API key is required.

From a clone of this repository, run the following commands.

```sh
cd example/showcase
flutter pub get
flutter run -d chrome
```

## Quickstart

Use **Flutter 3.50.0 or later** with **Dart 3.14 or later**. Resolve dependencies through Flutter. The generated library and client use Dart and have no widget dependencies. Add Fetch Quest as a regular dependency so generated code can import the runtime.

```sh
flutter pub add fetch_quest
```

### 1. Save your schema and operation

Create `schema.graphql` in the project root.

```graphql
type Query {
  book(id: ID!): Book
}

type Book {
  id: ID!
  title: String!
  authors: [Author!]!
}

type Author {
  name: String!
}
```

Create `books.graphql` alongside it.

```graphql
query GetBook($id: ID!) {
  book(id: $id) {
    label: title
    authors { name }
  }
}
```

### 2. Generate Dart

```sh
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart books.graphql
```

The generator uses constant primary constructors for operation and response classes. The generated `GetBook` constructor requires a string `id`. Its response has a nullable `book`, a non-null `label` from the alias, and a list of non-null authors. The unselected `Book.id` field is absent from the model.

### 3. Execute the query

In `lib/read_book.dart`, import the runtime and generated file. Pass your server's GraphQL endpoint to `readBook`.

```dart
import 'package:fetch_quest/fetch_quest.dart';

import 'books.g.dart';

Future<void> readBook(Uri endpoint) async {
  final client = GraphQLClient.http(endpoint);
  try {
    final result = await client.execute(const GetBook(id: '42'));
    for (final error in result.errors) {
      print(error.message);
    }
    if (result.data?.book case final book?) {
      print(book.label);
      for (final author in book.authors) {
        print(author.name);
      }
    }
  } finally {
    client.close();
  }
}
```

## Validation and generation

The `validate` command checks operations without writing Dart. You can list several files and share named fragments across them.

```sh
dart run fetch_quest validate --schema schema.graphql books.graphql
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart --check books.graphql
```

Validation counts executable operations, named fragments and document files separately. For example, `dart run fetch_quest validate --schema example/schema.graphql example/books.graphql` reports `Validated 2 operations and 1 fragment in 1 file.` The fragment is counted once even though both operations use it.

Run `dart run fetch_quest validate --config lib/books.fetch_quest.yaml --audit-scalars` to [find nullable scalar inputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#audit-nullable-inputs) where an encoder could silently turn a supplied value into null. For example, `UpdateShows.$shows[].capacity` identifies the field inside each list item. Use `--fail-on-scalar-risk` to make findings fail CI. Both flags work with direct file arguments.

Use `validate --group-scalars` to see the YAML location, count and up to three paths per scalar. Add `--json` to [annotate a shared mapping once across multiple manifests](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#combine-manifests-that-share-a-mapping) in GitHub Actions. To catch a risk moving from one field to another, [compare every path in CI](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#compare-scalar-findings-in-ci) with `--audit-scalars --json`. The [seat count example](https://github.com/glynskyi/fetch_quest/tree/main/example/patch) works with SDL and introspection JSON.

Add [`--json`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md) to `validate` for a versioned report. On failure, read `error.code` and any available file, line, column and GraphQL owner. For example, `invalidEnumDefault` at `Query.title(style:)` points to the argument whose default needs attention. The error object omits source snippets and literal values.

Use `--check` in CI to verify the generated file without writing it. A missing file gets its own error. For stale output the CLI reports the first differing line without printing the source. It also identifies differences caused solely by CRLF line endings. Run the same command without `--check` to regenerate the file. The CLI skips unchanged output and refuses to replace a file without the Fetch Quest header.

Try removing `(id: $id)` from the `book` field above. Running `validate` reports `books.graphql:2:3: Missing required argument or input field "id" on book.` Validation stops at the first error and leaves existing output untouched. Invalid inputs and stale output exit with status 1. Invalid command usage exits with status 64.

For tooling, import `package:fetch_quest/generator.dart`. The `validate` and `generate` functions take `schema` and `document` strings. Their `validateSources` and `generateSources` counterparts accept a map of filenames to document text, plus the schema string and optional schema filename. They throw `FormatException` on invalid or unsupported input. Both validation functions return a `ValidationSummary` record with `operationCount`, `fragmentCount` and `documentCount`.

By default, an implementation can deprecate an interface field only if the interface also deprecates it. For [schemas like GitHub's](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md), pass `--allow-deprecated-implementations` to both commands or set `allow_deprecated_implementations: true` in the manifest. This skips just that rule.

## Import a schema

To [download an introspection snapshot](https://github.com/glynskyi/fetch_quest/blob/main/doc/fetch-schema.md), set `GRAPHQL_TOKEN` in your environment and pass its name to the CLI. Omit `--token-env` for public endpoints. Use `--header-env X-Api-Key=BOOKS_API_KEY` for an API key.

```sh
dart run fetch_quest fetch-schema --endpoint https://api.example.com/graphql --token-env GRAPHQL_TOKEN --output schema.json
```

The command checks server capabilities and validates the snapshot before replacing an existing schema. Refresh it explicitly when the API changes. Generation and watch builds stay offline.

Use a local `.json` file from a GraphQL introspection query anywhere you pass a schema path, including the builder manifest. The CLI accepts the full response or its `data` object. No endpoint or credentials are needed during generation.

Try the [lookup example](https://github.com/glynskyi/fetch_quest/tree/main/example/lookup) from the repository root.

```sh
dart run fetch_quest validate --schema example/lookup/schema.json example/lookup/lookup.graphql
dart run fetch_quest generate --schema example/lookup/schema.json --output example/lookup/lookup.g.dart example/lookup/lookup.graphql
dart run example/lookup/lookup.dart
```

To review a deterministic SDL snapshot separately, run the following commands. The second checks for changes without writing.

```sh
dart run fetch_quest import-schema --input example/lookup/schema.json --output schema.graphqls
dart run fetch_quest import-schema --input example/lookup/schema.json --output schema.graphqls --check
```

Import converts the available metadata. Use `validate` to check the resulting schema and operations. Read warnings about missing metadata before trusting the output. For instance, an older introspection query may omit `__Type.isOneOf` even when the server enforces it. The importer cannot infer missing constraints, arbitrary applied directives or fields excluded by the query. Use the server's SDL when you need that information.

In Dart, `importIntrospection(jsonText)` from `package:fetch_quest/generator.dart` returns a record with `sdl` and `warnings`. For direct generation, pass a `schemaName` ending in `.json` and an `onWarning` callback to `generateSources` or `validateSources`. Diagnostics labeled `converted SDL` refer to the converted text returned by the importer.

### Diagnose enum defaults

For `title(style: Format = "HTML")`, when `HTML` is a member of `Format`, validation and generation report the owner and the fix.

```text
Invalid default for Query.title(style:). Expected enum Format. "HTML" is a string. Use HTML without quotes.
```

Write `style: Format = HTML` in SDL. An introspection snapshot stores GraphQL literals as text, so its JSON should contain `"defaultValue": "HTML"`. The importer preserves the supplied literal. Validation remains strict even if response decoding preserves unknown enums.

## OneOf inputs

An input marked `@oneOf` accepts exactly one non-null field. The schema declares each field as nullable and gives it no default value.

```graphql
input BookKey @oneOf { id: ID isbn: String }
type Query { title(key: BookKey!): String }

query Lookup($key: BookKey!) {
  title(key: $key)
}
```

Use one named constructor. Fetch Quest serializes only the selected field.

```dart
const byId = Lookup(key: BookKey.id('42'));
const byIsbn = Lookup(key: BookKey.isbn('9780132350884'));
print(byId.variables); // {key: {id: 42}}
```

A field variable inside a literal, such as `{id: $id}`, needs a non-null type such as `ID!`. For an optional outer argument, use [Optional](#mutations-and-optional-inputs) to omit the whole choice or send an explicit null.

## Generate with build_runner

To generate alongside other builders, put the quickstart schema and operation in `lib/graphql/`. Add the optional development dependencies.

```sh
flutter pub add 'dev:fetch_quest_builder:^0.0.25' 'dev:build_runner:^2.16.2+1'
```

Save the following as `lib/books.fetch_quest.yaml`. All paths start at the package root. The schema is excluded from operation matches. Shared fragments can live in any matched file.

```yaml
schema: lib/graphql/schema.graphql
operations:
  - 'lib/graphql/**/*.graphql'
```

Reserve `lib/books.fetch_quest.dart` for generated code. The runner can overwrite files at declared output paths. Import `books.fetch_quest.dart` from `lib/read_book.dart` and run a build, or use `dart run build_runner watch` during development.

```sh
dart run build_runner build
dart run build_runner build --only-check
```

The CLI can also use this manifest without either development dependency. Omit `--check` to write the library.

```sh
dart run fetch_quest validate --config lib/books.fetch_quest.yaml
dart run fetch_quest generate --config lib/books.fetch_quest.yaml --check
```

For a custom build tool, use [`FetchQuestProject.load`](https://pub.dev/documentation/fetch_quest/latest/config/FetchQuestProject/load.html) from `package:fetch_quest/config.dart`. The loader treats `./lib/books.graphql` and `lib/books.graphql` as one file and excludes the schema even when your finder returns Windows paths. Keep manifest paths relative to the package root with forward slashes.

See the [builder guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md) for scalar mappings, enum policy, multiple schemas, custom source directories, watch filters and instructions for coding agents.

## Share a fragment across operations

The [book query and mutation](https://github.com/glynskyi/fetch_quest/blob/main/example/books.graphql) both spread `BookSummary`. The two result models implement one Dart interface. You can pass either to the same function.

```dart
String summary(FragmentBookSummary book) =>
    '${book.label} (${book.status.value})';

final read = await client.execute(const GetBook(id: '42'));
if (read.data?.book case final book?) print(summary(book));

final edited = await client.execute(
  const EditBook(id: '42', patch: BookPatch(status: Optional.value(Status.PUBLISHED))),
);
if (edited.data?.editBook case final book?) print(summary(book));
```

Generate the operations and fragment together to share the interface. The [fragment guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/fragments.md) covers nested objects, lists and conditional spreads.

## Mutations and optional inputs

The [example schema](https://github.com/glynskyi/fetch_quest/blob/main/example/schema.graphql) defines a `BookPatch` input. A missing key lets the server apply its own default. Passing an explicit null can clear a nullable field.

```dart
const BookPatch().toJson();                                // {}
const BookPatch(subtitle: Optional.value(null)).toJson();  // {"subtitle": null}
const BookPatch(tags: Optional.value([])).toJson();        // {"tags": []}

final result = await client.execute(
  const EditBook(
    id: '42',
    patch: BookPatch(
      subtitle: Optional.value(null),
      status: Optional.value(Status.PUBLISHED),
    ),
  ),
);
```

Required variables and input fields are named constructor arguments. An omittable value uses `Optional<T>` and defaults to `Optional.absent()`. A non-null field with a default uses a non-null `T`, so callers can omit it but cannot pass null.

Use `Optional.ifNotNull` when a missing form value means “leave unchanged”. It keeps an empty string, an empty list, zero or false. To clear a field explicitly, use `Optional.value(null)`.

```dart
BookPatch editSubtitle(String? subtitle) =>
    BookPatch(subtitle: Optional.ifNotNull(subtitle));
```

## Interfaces, unions and conditional fields

The [catalog example](https://github.com/glynskyi/fetch_quest/blob/main/example/catalog.dart) searches for books and authors. Its [operations](https://github.com/glynskyi/fetch_quest/blob/main/example/catalog.graphql) use a union for search results and an interface for subscription events. The generator adds a type discriminator to the outgoing GraphQL document. Dart checks that the switch covers every generated case.

```dart
String label(SearchDataSearch item) => switch (item) {
  SearchDataSearchBook(:final title) => title ?? 'Book',
  SearchDataSearchAuthor(:final name) => name,
  SearchDataSearchUnknown(:final gqlTypeName) => 'New kind: $gqlTypeName',
};
```

In this example, `title @include(if: $details)` can be absent, so the generated field is nullable. The same rule applies to a conditional `__typename`. The generator uses a separate alias for the type discriminator when needed, so `gqlTypeName` still identifies the variant if the selected field is absent.

If the server introduces a new union member, the unknown case retains its type name and a read-only copy of its top-level JSON map. The model exposes shared scalar fields selected on an interface, such as `item.id`.

```sh
dart run fetch_quest generate --schema example/catalog.graphqls --unknown-enums preserve --output example/catalog.g.dart example/catalog.graphql
dart run example/catalog.dart
```

The demo also receives an enum value added after the client was generated. With `--unknown-enums preserve`, the decoder keeps its original spelling in a typed unknown case. Strict decoding is the default. See [enum compatibility](https://github.com/glynskyi/fetch_quest/blob/main/doc/enums.md) for a complete switch example.

## Custom scalars

For date-only `YYYY-MM-DD` and time-only `HH:mm` fields, use the [strict codecs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#strict-dates-and-times) in `package:fetch_quest/temporal.dart`. Run the [schedule example](https://github.com/glynskyi/fetch_quest/tree/main/example/temporal) with `dart run example/temporal/schedule.dart`.

Run [`dart run example/temporal/reminder.dart`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#patch-a-nullable-time) to leave a reminder unchanged, clear it or set a valid time. `TimeAdapter` rejects invalid hours and minutes before sending. `rejectNullEncoding` protects against a converter accidentally clearing a value.

Map API types such as `Instant` to `DateTime` or to a Dart extension type. Put the type, import and two conversion function names in a [scalar mapping file](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md). Pass `--scalars scalars.yaml` to `validate` and `generate`. The generator handles missing keys, nulls and list elements around each codec. Unmapped scalars use JSON-compatible values.

A failed conversion can clear a nullable field in a patch mutation. Set [`rejectNullEncoding: true`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#prevent-accidental-clears) on that scalar and regenerate. If a supplied value encodes as null, `ScalarEncodingException` identifies the field, for example `UpdateShows.$shows[1].capacity`. You can still omit the field or clear it explicitly. Try `dart run example/patch/update.dart`.

Already have date and time models? [Keep your existing types](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#keep-your-calendar-models) with `DateAdapter<T>` and `TimeAdapter<T>`. They check the original fields before constructing a date or duration.

## Custom directives

Operations can use directives declared in your schema. This query passes the buyer's country to Shopify with [`@inContext`](https://shopify.dev/docs/storefronts/headless/building-with-the-storefront-api/in-context).

```graphql
query ReadProduct($handle: String!, $country: CountryCode)
@inContext(country: $country) {
  product(handle: $handle) { title }
}
```

```dart
final result = await client.execute(
  const ReadProduct(
    handle: 'jacket',
    country: Optional.value(CountryCode.CA),
  ),
);
```

The compiler checks each directive's location, arguments, variables and repeated uses against its declaration. The generated operation sends it to the server unchanged. Directives work on operations, fields, fragments and variable definitions, such as Hasura's [`@cached`](https://hasura.io/docs/2.0/caching/caching-config/) on a query or Shopify's [`@idempotent`](https://shopify.dev/docs/api/usage/idempotent-requests) on a mutation field.

If your schema file is missing a declaration, add it yourself.

```graphql
directive @cached(ttl: Int! = 60, refresh: Boolean! = false) on QUERY
```

Custom directives do not change the generated types, so the server must still return every non-null field you select. The compiler rejects `@defer` and `@stream` even if the schema declares them, because the client expects a single response.

## Reuse a normalized cache

Import `package:fetch_quest/cache.dart` and connect an existing `GraphQLCache` from `package:graphql/client.dart`. Keep a separate store for each endpoint and user.

A mutation can succeed while the query still shows an old value if the store cannot identify the updated object. Run the audit to find missing `__typename` and key fields. With this repository's Book example, the first command reports six missing selections and the second adds them to the generated requests.

```sh
dart run fetch_quest validate --group-cache --schema example/schema.graphql example/cache.graphql
dart run fetch_quest generate --add-cache-keys --schema example/schema.graphql --output example/cache.g.dart example/cache.graphql
```

For build_runner, set `add_cache_keys: true` in the manifest. The default looks for a selectable `id` of type `ID`, `Int` or `String`. [Configure custom keys](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#match-the-stores-key-policy) to match the store. Automatic fields change the request document and its persisted hash. The generated Dart models keep only the fields you requested.

**Check both sides of a cache update.** If the mutation or query omits a custom scalar ID, a cache-first read can return the old value after a successful write. `--group-cache` flags these IDs for review even with automatic keys enabled. Use `validate --cache-operations` to see how many paths need each key and how many have a conflict. For example, a query can fetch the same type under two aliases but select its ID under only one.

Run `--fail-on-cache-advice` in CI to flag unresolved custom IDs. Add [`--fail-on-deprecated-cache-key`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#replace-a-deprecated-interface-key) to catch active deprecated keys even when automatic selection fills every path. [Try a union with a deprecated ID and an explicit opt-out](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#review-both-sides-of-a-union-update).

[See how to configure both operations and refresh a stale entry](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#roll-out-a-custom-scalar-id).

```dart
final cache = GraphQLCacheAdapter(
  read: store.readQuery,
  write: store.writeQuery,
);
const book = CachedBook(id: '42');
await client.executeCached(book, cache: cache);
await client.executeCached(const PublishBook(id: '42'), cache: cache);
print(cache.read(book)?.book?.status);
```

Queries read the store first. Mutations always go to the server. Use `CachePolicy.networkOnly` to refresh a query or `CachePolicy.noCache` to bypass the store. Run the [offline example](https://github.com/glynskyi/fetch_quest/blob/main/example/cache.dart) or follow the [graphql and Ferry guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md) for normalization, error handling and invalidation.

## Refresh a query on events

When a notification tells you a book changed, read its current title. Pass any Dart stream as `refreshOn`. The client ignores the event contents and uses the same query variables for each request.

```dart
final books = client.watchQuery(
  const GetBook(id: '42'),
  refreshOn: bookChanges,
  timeout: const Duration(seconds: 10),
);
final listener = books.listen(
  (result) => print(result.data?.book?.label),
  onError: (Object error) => print('Refresh failed: $error'),
);

// When the screen closes
await listener.cancel();
```

Listening fetches the first snapshot. The client runs one read at a time per watch and emits each result, including partial data. While paused, the watch keeps listening for signals and queues at most one read for resume. When the signal stream ends, the watch finishes any pending reads and closes.

Results [compare by their contents](#compare-results-and-operations), so you can skip a refresh that changes nothing.

```dart
final changedBooks = client
    .watchQuery(const GetBook(id: '42'), refreshOn: bookChanges)
    .distinct();
```

`distinct` compares each result with the last one it passed on, including errors, extensions, HTTP status and retry delay. If your server adds something like a request ID to every response, compare just the data with `.map((result) => result.dataOrThrow).distinct()`. Partial results then arrive as stream errors. Errors do not reset the comparison. After a failed read, a result equal to the last one is still skipped, so keep that result on screen.

The timeout applies to each read. A failed request or signal source error reaches `onError`. The next signal can refresh the query again. Canceling the listener stops listening for signals, requests cancellation of the current read and discards late results.

Generated queries implement `GraphQLQuery<T>` and work with both `execute` and `watchQuery`. Dart rejects generated mutations at the `watchQuery` call site. Run [the offline example](https://github.com/glynskyi/fetch_quest/blob/main/example/watch_query.dart) with `dart run example/watch_query.dart` to see the title change from `First edition` to `Second edition`.

## Subscriptions

Try a live subscription with [Entur's public transit API](https://github.com/glynskyi/fetch_quest/tree/main/example/live_subscription). Run `dart run example/live_subscription/transit.dart` from the repository root to receive two batches of Oslo line updates. The example runs on the Dart VM without an API key.

Use the [catalog operations](https://github.com/glynskyi/fetch_quest/blob/main/example/catalog.graphql) with a server that supports `graphql-transport-ws`. Queries and mutations use `execute`. Subscriptions use `subscribe` and return a stream.

```dart
final client = GraphQLClient.http(
  httpEndpoint,
  subscriptionTransport: WebSocketSubscriptionTransport(
    socketEndpoint,
    reconnectDelays: const [Duration(seconds: 1), Duration(seconds: 15)],
    repeatLastReconnectDelay: true,
  ),
);
try {
  await for (final event in client.subscribe(const WatchCatalog())) {
    if (event.data?.updated case final item?) {
      print('Updated ${item.gqlTypeName} #${item.id}');
    }
  }
} finally {
  client.close();
}
```

By default each listener opens its own socket. Set `shareConnection: true` on `WebSocketSubscriptionTransport` to [multiplex concurrent subscriptions](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#share-one-websocket) on that transport. Use a separate transport per account. Canceling the last listener closes the connection. At sign-out, cancel listeners and call `await transport.close()` to [end the session](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#end-a-shared-session) for every client using that transport. Use `connectionParams` for protocol authentication or `upgradeHeaders` for native HTTP upgrade credentials.

The example waits one second after the first transient failure, then 15 seconds after each subsequent failure. Cancel the listener to stop retrying. By default, retries stop at the end of `reconnectDelays`, and an empty schedule disables retries. A reconnect can skip or repeat events.

Use [`subscribeWithSnapshot`](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#combine-a-subscription-with-a-snapshot) to query the current state when listening starts and after each resubscription. Your merge functions decide which readings to keep [when each field has a timestamp](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#when-each-field-has-a-timestamp). Run [`dart run example/recovery.dart`](https://github.com/glynskyi/fetch_quest/blob/main/example/recovery.dart) to see a delayed query update cadence while keeping a cyclist's newer live speed.

For manual refreshes, pass [`onResubscribe`](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#reconcile-after-reconnecting) to `subscribe` or `subscribeRaw`. Only that listener gets the callback, even when two screens watch the same item. It runs when the client queues a repeat subscription. The server may still reject it.

Run `dart run example/reconcile.dart` to see a quiet feed recover a missed update. The [offline example](https://github.com/glynskyi/fetch_quest/blob/main/example/reconcile.dart) queries the latest book and compares server revisions so a slow response cannot replace a newer event.

Already have a streaming client? [`GraphQLSubscriptionTransport.fromCallback`](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#custom-transports) connects a response stream to the generated decoder. The [adapter example](https://github.com/glynskyi/fetch_quest/blob/main/example/adapter.dart) shows where to call `onQueued()` so only the listener that reconnects refreshes its data.

On native platforms, `pingInterval` checks that the socket still responds even when a subscription has no new events. Add `resetRetriesAfter` to restart the schedule after a stable subscription. The [subscription guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md) covers terminal errors, browser support and recovering missed updates.

When a user switches accounts, cancel the old listener before starting the next one. Run [`dart run example/session_switch.dart`](https://github.com/glynskyi/fetch_quest/blob/main/example/session_switch.dart) to see a [delayed credential lookup](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#switch-accounts-while-credentials-are-pending) finish after the replacement session connects.

## HTTP, errors and raw documents

Reuse a `GraphQLClient` across requests and close it when finished. `GraphQLClient.http` sends UTF-8 JSON POST requests. Set `headers` for fixed values. Use `requestHeaders` to read a fresh token from your sign-in provider before each request.

```dart
final client = GraphQLClient.http(
  endpoint,
  requestHeaders: (request) async => {
    'Authorization': 'Bearer ${await readFreshToken()}',
  },
  requestTimeout: const Duration(seconds: 15),
);
final book = await client.execute(
  const GetBook(id: '42'),
  timeout: const Duration(seconds: 5),
);
```

The timeout includes waiting for credentials and reading the response body. A mutation might already have reached the server when a timeout occurs. Fetch Quest does not retry HTTP requests. Run `dart run example/authenticated.dart` for an [offline example](https://github.com/glynskyi/fetch_quest/blob/main/example/authenticated.dart) that shares one token lookup between concurrent requests.

Import `package:fetch_quest/reconciliation.dart` and use [`reconcileMutation`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#can-i-submit-the-edit-again) with a generated `GraphQLMutation<T>` and `GraphQLQuery<T>`. It sends the mutation once and can run one follow-up query with its own deadline. HTTP 429 or a positive [`retryAfter`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#check-when-the-server-suggests-trying-again) on the result or exception skips the immediate query. Keep the edit pending.

When `outcome.canRecover` is true, [`recoverAfterBackoff`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#schedule-one-delayed-read) can check the same record once after the delay. Use the same client that sent the edit. Closing it cancels recovery. The [sign-out example](https://github.com/glynskyi/fetch_quest/blob/main/example/delayed_read.dart) handles a partial response, a second HTTP 429 and a credential lookup that finishes after switching accounts. Neither helper replays the mutation.

Run [`dart run example/mutation_outcome.dart`](https://github.com/glynskyi/fetch_quest/blob/main/example/mutation_outcome.dart) to see the difference between a confirmed edit and a matching read. Finding a published book tells you its current state. Another editor could have published it.

You can inject a [package:http](https://pub.dev/packages/http) client or implement `GraphQLTransport.send`. You own injected clients. The [HTTP guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md) covers cancellation, timeouts and header precedence.

For a one-off request, `executeRaw` sends text without local validation or generation.

```dart
final result = await client.executeRaw(
  r'query Title($id: ID!) { book(id: $id) { title } }',
  operationName: 'Title',
  variables: {'id': '42'},
);
print(result.data?['book']);
```

- A `GraphQLResult<T>` can hold both `data` and `errors`. Inspect each error's message, path, source locations and extensions. Response-level extensions are available separately.
- Read [`statusCode`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#read-the-http-status) on a result or exception to see the HTTP status when available. The built-in client keeps the status and the parsed `Retry-After` delay even for partial results and interrupted response bodies. A status alone cannot confirm that a mutation took effect.
- A `GraphQLTransportException` reports a failed request or unsuccessful HTTP status. Read [`failureKind`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#classify-a-transport-failure) to distinguish a timeout from a native socket or TLS error without logging the cause. A response labeled `application/graphql-response+json` is parsed for GraphQL errors even on a non-2xx status.
- A `GraphQLProtocolException` reports a failure during encoding, parsing or typed decoding. If the typed decoder failed, `rawResult` retains the parsed response, including any GraphQL errors. Both `rawResult` and `cause` can contain application data.
- For either failure, check [`requestStage`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#how-far-did-the-request-get) before deciding what to do with a failed mutation.

## Partial data

When a call requires complete data, read `dataOrThrow`. It throws `GraphQLResponseException` for any GraphQL error or a null data object. The exception keeps the original result, including partial data, in `result`. A nullable field inside a valid data object can still be null.

```dart
final response = await client.execute(const GetBook(id: '42'));
final book = response.dataOrThrow.book;
```

Use `mapData` when a repository needs to return a smaller model and keep the errors and extensions from the server. The same method works on query results, mutation results and individual subscription events.

```dart
final response = await client.execute(const GetBook(id: '42'));
final title = response.mapData((data) => data.book?.label);
if (title.data case final label?) print(label);
for (final error in title.errors) {
  print(error.message);
}
```

`isPartial` is true when the current result has non-null data and at least one error. A mapper can return null, so check the original response if you need to know whether the server returned partial data. If the input data is null, Fetch Quest skips the mapper and keeps the errors. The [offline example](https://github.com/glynskyi/fetch_quest/blob/main/example/partial_data.dart) displays one available book and groups two failures by their response aliases.

## Compare results and operations

Generated results, inputs and operations are equal if they have the same class and contents. `Optional` and `GraphQLResult` compare the same way. In a test, you can record the operations your code sends and compare them with the ones you expect.

```dart
expect(sent, [
  EditBook(
    id: '42',
    patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
  ),
]);
```

Operations also work as map keys, for example to share one request between two screens in the same session. Equality uses Dart input values before serialization.

- Lists compare in order and maps by key. An omitted input differs from an explicit null.
- Results of different operations are never equal, even if they share a fragment.
- Custom scalars use the `==` of their Dart type. See [how to define it](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#comparing-values) for your own classes.
- Dart does not allow objects with their own `==` in constant sets or as constant map keys. Leave out `const` there.
- Keep nested lists and maps unchanged while a value is in a set or used as a map key.

## Supported features

| Area | Available in 0.0.31 | Limits |
| --- | --- | --- |
| Generation | Standalone CLI, optional build_runner builds and watch mode, read-only CI checks | One schema and one generated library per manifest. The runner sees only files in its target sources. |
| Schema | Local SDL or introspection JSON, type extensions, interfaces, unions, enums, OneOf inputs and scalars | One local schema per library. Run `fetch-schema` separately. Snapshot metadata depends on server support. |
| Operations | Named queries, mutations and subscriptions, aliases, variables, defaults, `__typename`, `@skip`, `@include` and [custom directives](#custom-directives) declared in the schema | No `@defer`, `@stream`, conditional subscription roots or anonymous operations in generated code. |
| Fragments | Named and inline fragments, merged fields and reusable Dart interfaces for guaranteed selections | Use every supplied fragment. A conditional spread alone cannot guarantee an interface. |
| Types | Sealed variants, nested list nullability, typed enums, opt-in preservation of new enum members, scalar codecs and comparison by content | Use variables for structured custom scalar inputs. |
| Validation | Interface contracts, built-in directive checks, input coercion, required arguments, variable positions, field merging and cycles | Partial specification coverage. Custom directives applied inside the schema are unchecked. The compiler limits nesting and selection expansion. |
| Execution | Generated and raw operations, event-driven query refreshes, HTTP POST with dynamic headers and timeouts, normalized cache integration with optional key generation, WebSocket subscriptions with multiplexing, retry recovery and native pings | Bring your own store. No event replay or built-in HTTP/2 or HTTP/3 negotiation controls. Browsers cannot set upgrade headers or control pings. |

`ID` and `String` map to `String`, `Int` to `int`, `Float` to `double`, and `Boolean` to `bool`. Generated encoders and decoders check that GraphQL `Int` values are between −2,147,483,648 and 2,147,483,647 inclusive and `Float` values are finite. These checks also apply inside lists and input objects. Custom scalars use their own codecs.

Generated identifiers retain GraphQL spelling when possible. A leading underscore gains a `gql` prefix. Reserved names and collisions gain numeric suffixes. JSON keys and operation names keep their wire spelling.

## Development

```sh
dart analyze --fatal-infos
dart test
dart run benchmark/benchmark.dart
dart run benchmark/partial_data.dart
```

The [public API checks](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md)
cover 102 read-only queries across 100 distinct GraphQL schemas. The report
explains the two schema adjustments and how to replay captured responses offline.

The [benchmark](https://github.com/glynskyi/fetch_quest/blob/main/benchmark/README.md) measures validation, generation and response decoding separately. The [roadmap](https://github.com/glynskyi/fetch_quest/blob/main/doc/roadmap.md) describes the next milestones and their release checks. Report reproducible failures with a small schema, operation and expected result in the [issue tracker](https://github.com/glynskyi/fetch_quest/issues).

[MIT license](https://github.com/glynskyi/fetch_quest/blob/main/LICENSE)
