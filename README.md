<img src="https://raw.githubusercontent.com/glynskyi/fetch_quest/main/doc/brand/fetch-quest-like.webp" alt="Fetch Quest retriever pointing up with a violet gem. Like, please!" width="108" align="right">

# Fetch Quest

[![Fetch Quest on pub.dev](https://img.shields.io/pub/v/fetch_quest)](https://pub.dev/packages/fetch_quest)
[![Pub points](https://img.shields.io/pub/points/fetch_quest)](https://pub.dev/packages/fetch_quest/score)
[![Flutter CI on main](https://github.com/glynskyi/fetch_quest/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/glynskyi/fetch_quest/actions/workflows/ci.yml)
[![500 public GraphQL schemas in the interoperability tests](https://img.shields.io/badge/GraphQL-500_schemas-8250df)](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md)
[![MIT license](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/glynskyi/fetch_quest/blob/main/LICENSE)

Catch GraphQL mistakes before they reach your Flutter app. Fetch Quest validates operations against a local schema, generates typed Dart models for the fields you select, and runs queries, mutations and subscriptions.

**Using Codex or Claude Code?** Open your project and paste this [setup prompt](https://github.com/glynskyi/fetch_quest/blob/main/doc/agent-setup.md).

```text
Install the latest Fetch Quest skill in this project from
https://github.com/glynskyi/fetch_quest/tree/main/skills/fetch-quest
Use it for all GraphQL work and save that rule in the project instructions.
Set up and test every schema and operation. Keep our client and build workflow.
```

**Already using a GraphQL client?** Keep it. Try Fetch Quest as a development dependency and check one operation without writing any Dart files.

```sh
flutter pub add dev:fetch_quest
dart run fetch_quest validate --schema schema.graphql books.graphql
```

Use your own paths and include any shared fragments. [Try the Books example](#quickstart) or [compare the same 16 operations in Fetch Quest and graphql_codegen](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation-comparison.md).

**Flutter 3.50.0+ · Dart 3.14+** · [Migrate one query](#migrate-one-query) · [Claude Code and Codex](https://github.com/glynskyi/fetch_quest/blob/main/doc/agent-setup.md) · [Supported features](#supported-features)

Generate from SDL or introspection JSON. Use the CLI or [build_runner](#generate-with-build_runner) to share fragments, map custom scalars and switch over sealed unions. Reuse an existing cache or stream updates through a [WebSocket subscription](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md).

## Quickstart

Run this example in a Flutter project. After package installation it works offline, with no server, token or build_runner.

### 1. Save your schema and operation

Create `schema.graphql` in the project root.

```graphql
type Query { book(id: ID!): Book }
type Book { id: ID! title: String! authors: [Author!]! }
type Author { name: String! }
```

Save `books.graphql` beside it. The alias `label: title` becomes `book.label` in Dart.

```graphql
query GetBook($id: ID!) {
  book(id: $id) {
    label: title
    authors { name }
  }
}
```

The generated call is `await client.execute(const GetBook(id: '42'))`. Dart checks that the ID is present.

**Try a failure.** With the dev dependency above, replace the operation with `query Read { book { title } }` and run `validate`. It exits 1 and points to the missing argument.

```text
fetch_quest: books.graphql:1:14: Missing required argument or input field "id" on book.
```

Restore `GetBook`. The same check now passes. Stop here if you only want validation in CI. Add `--json` for a [structured diagnostic](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md).

### 2. Generate Dart

Generated files import the runtime. Add Fetch Quest under `dependencies`, or move its existing entry there from `dev_dependencies` and run `flutter pub get`.

```sh
flutter pub add fetch_quest
dart run fetch_quest generate --schema schema.graphql --output lib/books.g.dart books.graphql
```

`GetBook` requires a string ID. Its response has a nullable book, a non-null label and a list of authors. The schema's `Book.id` is absent from the model because the query never selected it.

### 3. Read the result offline

Save this Dart VM example as `lib/read_book.dart`. The decoder takes the inner `data` object from a GraphQL response.

```dart
import 'dart:io';

import 'books.g.dart';

void main() {
  const operation = GetBook(id: '42');
  final data = operation.decode({
    'book': {
      'label': 'A Small Planet',
      'authors': [
        {'name': 'Ada Green'},
      ],
    },
  });
  if (data.book case final book?) {
    stdout.writeln('${book.label} by ${book.authors.single.name}');
  }
}
```

```sh
dart run lib/read_book.dart
# A Small Planet by Ada Green
```

### 4. Execute the query

With your endpoint, use the same operation over HTTP. The server can return partial data and errors together. This function returns both to the caller.

```dart
import 'package:fetch_quest/fetch_quest.dart';

import 'books.g.dart';

Future<GraphQLResult<GetBookData>> readBook(Uri endpoint) async {
  final client = GraphQLClient.http(endpoint);
  try {
    return await client.execute(const GetBook(id: '42'));
  } finally {
    client.close();
  }
}
```

In an app, reuse a client for the session. [Set headers and deadlines](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md), inspect `result.errors` and read `result.data?.book?.label`. Use `dataOrThrow` when any GraphQL error should fail the read.

## Migrate one query

Keep the existing client, widgets and normalized cache while you compare one read. With graphql_codegen, [preview a manifest](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#preview-a-graphql_codegen-configuration) from a local build.yaml. Generate into a separate file and replay a fixture through both decoders. Compare variables, partial errors and network request counts before switching a caller. Send each mutation through one client.

Before switching, [compare operation inputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-operation-inputs) to find new required variables. Add [`--compare-outputs --compare-defaults`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-selected-outputs) to catch nullable list items and changed pagination defaults even when the query stays the same. [Check a mock response](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#check-a-mock-response) to see all missing fields at once. If both clients share a store, [require the cache types](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-readers-and-writers) you expect them to update.

| What we tested | Result |
| --- | --- |
| [Same 16 operations, two generators](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation-comparison.md) | Fetch Quest 1.0.0 rejected all 10 invalid operations. graphql_codegen 3.0.2 rejected 2. Both produced analyzable Dart for all 6 valid controls, including a query named `main`. |
| [Both generators in one build](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#run-both-generators-in-one-build) | The Books fixture checks the same decoded fields, omitted values, explicit nulls and empty lists. |
| [Two real cache stores](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#observe-a-write-in-an-existing-screen) | 17 tests cover graphql and Ferry stores, including an existing graphql screen reacting to a mutation. A cache hit for one reader can still miss for another reader that expects more fields. |
| [500 public GraphQL schemas](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) | 102 recorded responses across 100 API schemas. [400 more public schemas](https://github.com/glynskyi/fetch_quest/blob/main/doc/more-schemas.md) add 1,600 synthetic reads across both enum modes. |

These tests measure specific workflows. They cover neither the full specification nor execution speed. Keep your existing UI integration if you rely on generated hooks, optimistic updates or reactive cache notifications.

[Migration guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md) · [GraphQL client and Ferry examples](https://github.com/glynskyi/fetch_quest/blob/main/skills/fetch-quest/references/migrate.md) · [Install the assistant skill](https://github.com/glynskyi/fetch_quest/blob/main/doc/agent-setup.md)

## Generate with build_runner

Use the CLI alone, or install [fetch_quest_builder](https://pub.dev/packages/fetch_quest_builder) for build_runner and watch mode. Both workflows can share a manifest.

Move the two GraphQL files into `lib/graphql/`. Save `lib/books.fetch_quest.yaml` with paths relative to the project root.

```yaml
schema: lib/graphql/schema.graphql
operations:
  - lib/graphql/books.graphql
```

```sh
flutter pub add dev:fetch_quest_builder dev:build_runner
dart run build_runner build
dart run build_runner build --only-check
dart run fetch_quest generate --config lib/books.fetch_quest.yaml --check
```

Switch the import in `read_book.dart` to `books.fetch_quest.dart`. Retire the earlier `books.g.dart` only once no callers use it. Run `dart run build_runner watch` during development. For checked-in output, run the two checks **before** regeneration in CI. [Builder setup and troubleshooting](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md)

## Supported features

[Upgrading to 1.0](https://github.com/glynskyi/fetch_quest/blob/main/doc/compatibility.md) · [Compare request hashes and cache keys](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-request-documents) · [Validation coverage](https://github.com/glynskyi/fetch_quest/blob/main/doc/conformance.md)

| Task | Where to start |
| --- | --- |
| Validate in CI | [Check schemas and documents](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md) and catch stale Dart files with `generate --check`. |
| Share models | Use [fragments](https://github.com/glynskyi/fetch_quest/blob/main/doc/fragments.md), switch over sealed unions and interfaces, and [preserve unknown enum values](https://github.com/glynskyi/fetch_quest/blob/main/doc/enums.md). |
| Update only one field | [Omit a value or send an explicit null](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#mutations-and-optional-inputs). [Audit custom scalar codecs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md) to catch accidental clears. |
| Reuse a store | [Adapt a normalized cache](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md), inspect missing or conflicting keys per operation and reject deprecated IDs in CI. |
| Stream updates | [WebSocket subscriptions](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md) use `graphql-transport-ws` with optional multiplexing and reconnect. Reconcile any missed events after reconnecting. |
| Handle partial results | [Read usable data alongside errors](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#partial-data). Recover uncertain writes with a read before considering a retry. |

**[Current limits](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#supported-features).** Flutter is required for dependency resolution. Each manifest produces one library from one local schema. Generation requires named operations. Validation covers part of the GraphQL specification. Incremental delivery (`@defer` and `@stream`), conditional subscription roots, generated Flutter widgets and automatic event replay are outside the current feature set.

### Import a schema

Use SDL or an introspection JSON snapshot. [Download a schema](https://github.com/glynskyi/fetch_quest/blob/main/doc/fetch-schema.md) separately using credentials from the environment, then validate and generate offline.

### OneOf inputs

[Named constructors](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#oneof-inputs) let callers pass exactly one lookup key such as a book ID or ISBN.

### Custom directives

[Declare executable directives](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#custom-directives) in the schema. Fetch Quest also checks SDL directive locations, arguments and repeatability. See [validation coverage](https://github.com/glynskyi/fetch_quest/blob/main/doc/conformance.md) for exceptions.

### Refresh a query on events

Pass a stream to [`watchQuery`](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#refresh-a-query-on-events) to refetch after a signal. It does not listen for arbitrary writes to the store.

### Compare results and operations

[Value equality](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#compare-results-and-operations) lets `distinct()` suppress repeated results. Use ordinary sets and maps for generated values with custom equality.

## Examples

From a repository checkout, run `flutter pub get` first.

- **Offline** — `dart run example/example.dart` reads and publishes a book through mock HTTP. [Try the mutation or a subscription](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md#offline-example).
- **Public API** — [Framecast](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) explores AniList unions and shows the actual query and variables in Flutter. No API key required.
- **Authenticated API** — [GitHub GraphQL](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md) decodes issues and pull requests with the GitHub CLI.

[All recipes](https://github.com/glynskyi/fetch_quest/blob/main/doc/recipes.md) · [Benchmarks](https://github.com/glynskyi/fetch_quest/blob/main/benchmark/README.md) · [Road to 1.0](https://github.com/glynskyi/fetch_quest/blob/main/doc/one-point-zero.md) · [Report a small reproduction](https://github.com/glynskyi/fetch_quest/issues) · [MIT license](https://github.com/glynskyi/fetch_quest/blob/main/LICENSE)
