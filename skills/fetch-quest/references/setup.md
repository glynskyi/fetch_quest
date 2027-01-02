# Validate, configure and run Fetch Quest

Tested with [core 1.0.4](https://pub.dev/packages/fetch_quest/versions/1.0.4) and [builder 1.0.0](https://pub.dev/packages/fetch_quest_builder/versions/1.0.0). These releases require Flutter ≥3.50.0 and Dart ^3.14.0, including CLI-only use. Check the target releases' pubspecs and changelogs for newer requirements. Report a solver conflict before proposing an SDK or dependency upgrade. For a requested future release, verify publication and builder compatibility first.

## Start with the project's files

Use the consuming package directory for paths. Resolve dependencies through Flutter. With an FVM pin, prefix both `flutter` and `dart` commands with `fvm`. Check the owning workspace's lockfile and existing path, git or hosted sources before editing. A check against a path override cannot verify a hosted release.

For project setup, inventory every package's local schemas, operation files, shared fragments and generator inputs. Check for documents embedded in Dart as well. Match each operation to its API using existing configuration. If a schema or mapping is missing, continue with the other APIs and ask for the unresolved inputs. Use the Books example below only in an empty project.

For each API, validate the full set of operations. Generate into its own library with the project's workflow, check freshness, analyze generated code and callers, and exercise decoding with offline fixtures. Include a mock stream for subscriptions. Leave existing production callers in place. If generation is blocked, run any available validation and report the gap.

- Validation only, no generated imports — `flutter pub add dev:fetch_quest` if missing. Skip adding the builder. Run `dart run fetch_quest validate --schema lib/schema.graphql lib/read.graphql` with actual paths, or `dart run fetch_quest validate --config lib/api.fetch_quest.yaml`. Append `--json` for CI. Read the exit status. A validation error exits 1. For 1.0, use `--all-errors --json` for one error per independent operation (version 2). Default JSON v1 reports the first error. Fix schema or parse errors first and rerun. Keep checks read-only when the request is diagnostic.
- Generated library or runtime — `flutter pub add fetch_quest`. If the core is already a dev dependency, move the existing constraint to `dependencies` and run `flutter pub get`. Keep a single entry. For a CLI-only generator use `dart run fetch_quest generate --schema lib/schema.graphql --output lib/read.g.dart lib/read.graphql`. Add `--check` to verify without replacing the file.
- Continuous generation — add the optional builder only if requested or appropriate for the app. A successful CLI path is independently useful. Use one output owner.

## One manifest for either workflow

For a new project with no local operation, use this self-contained example. Create only unused files. In an existing app replace the sample with its schema, operations and conventions.

**lib/books/schema.graphql**

```graphql
type Query { book(id: ID!): Book }
type Book { id: ID! title: String! }
```

**lib/books/query.graphql**

```graphql
query GetBook($id: ID!) { book(id: $id) { label: title } }
```

**lib/api.fetch_quest.yaml**

```yaml
schema: lib/books/schema.graphql
operations:
  - lib/books/query.graphql
```

Use forward slashes and package-root paths even inside nested manifests. Quote globs such as `'lib/books/**/*.graphql'`. Every pattern must match. Include all used fragments, exclude unrelated documents and keep each independent schema in a separate manifest. Use an existing local SDL or introspection `.json` snapshot. Reserve `lib/api.fetch_quest.dart` for this manifest. Check for collisions before writing.

```sh
dart run fetch_quest validate --config lib/api.fetch_quest.yaml
dart run fetch_quest generate --config lib/api.fetch_quest.yaml
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
dart analyze --fatal-infos lib/api.fetch_quest.dart
```

**Offline smoke test on the Dart VM.** Put this file beside the generated library as `lib/read_book.dart` in the sample app or adapt it into the project's tests. Run `dart run lib/read_book.dart`. It must print `A Small Planet`. The decoder takes the inner GraphQL data map. An execution test should also include the outer envelope, partial errors and transport failures.

```dart
import 'dart:io';

import 'api.fetch_quest.dart';

void main() {
  const operation = GetBook(id: '42');
  final data = operation.decode({
    'book': {'label': 'A Small Planet'},
  });
  if (operation.variables['id'] != '42' ||
      data.book?.label != 'A Small Planet') {
    throw StateError('Unexpected wire variables or response');
  }
  stdout.writeln(data.book?.label);
}
```

With an approved endpoint, use `GraphQLClient.http(endpoint)` from `package:fetch_quest/fetch_quest.dart`, `await client.execute(operation)`, and inspect both `result.data` and `result.errors`. Close a client you own at the end of its lifetime. The caller owns an injected HTTP client.

## Optional builder

Use `flutter pub add dev:fetch_quest_builder dev:build_runner` for missing dependencies. Check the resolved core against the builder's allowed range. The 1.0 builder requires core `^1.0.0`. This pair was exercised with build_runner 2.16.2+1 and 2.17.2. graphql_codegen 3.0.2 needs build 4. Prefer the CLI to forcing an incompatible graph. Preserve existing builders, `generate_for` filters and target sources. The manifest, SDL, operation files, fragments and mappings must be visible to the target.

```sh
dart run build_runner build
dart run build_runner build --only-check
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
```

Use a full first build and review unrelated output changes. For day-to-day watch use `dart run build_runner watch --build-filter='lib/api.fetch_quest.dart'`. Filter on the output. Avoid running two runners on the same package. Use the CLI to diagnose a manifest while watching. In CI with checked-in files, run the check commands **before** regeneration. With ignored outputs, first generate and then analyze and test.

A filtered `--only-check` can still flag outputs owned by Drift, injectable or another builder. Preserve those files. Check each GraphQL manifest with `generate --check`, then run the full unfiltered builder check in a clean checkout with all generators installed. Report any remaining differences by generator.

For a quick CI check, run the following in a fresh checkout with committed outputs. Stop on the first failure. Adapt the final test to the project.

```sh
set -e
flutter pub get
dart run fetch_quest validate --config lib/api.fetch_quest.yaml --json
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
dart run build_runner build --only-check
dart analyze --fatal-infos lib/api.fetch_quest.dart
dart analyze --fatal-infos
dart run lib/read_book.dart
```

Omit the runner command for CLI-only consumers. To test the check in an isolated copy, change `{ label: title }` to `{ id label: title }`. Validation still passes. Each freshness check should exit 1 and preserve the generated file. Use the exit code even if the build summary mentions outputs. Restore the query. Analyze the generated library and a real caller even when the file is current. The 1.0 generator reserves `main` and may assign a suffixed Dart name.

## Settings that need a decision

| Need | Configuration and verification |
| --- | --- |
| Refresh an authenticated schema | Only when requested, use `dart run fetch_quest fetch-schema --endpoint https://api.example.com/graphql --token-env GRAPHQL_TOKEN --output lib/books/schema.json` with the approved endpoint. Use an environment variable name, never a secret on the command line. Review schema diffs and snapshot sensitivity before committing. Point `schema` at the JSON. |
| Unknown enums | Default `reject` fails on new values. Set `unknown_enums: preserve` only with a tested fallback and a review of generated type changes. |
| Custom scalar | Add `scalars: lib/scalars.yaml` to the manifest. Map the scalar to a Dart type and public top-level codec functions. Imports resolve from the generated library. Validate actual format, ranges, timezone policy and null behavior with boundary tests. |
| Normalized cache | Run `dart run fetch_quest validate --config lib/api.fetch_quest.yaml --cache-operations --json`. Match the store's key policy first. Opting into `add_cache_keys: true` changes sent documents, which can invalidate persisted operation hashes. Test the actual readers and writers as described in [migration](migrate.md). |
| CI policies | Audit with `--audit-scalars` and `--audit-cache`. Enable `--fail-on-scalar-risk`, `--fail-on-cache-risk`, `--fail-on-cache-advice` and `--fail-on-deprecated-cache-key` as appropriate. Disabled IDs may pass every check while an existing reader misses. |

With core 1.0.1 or later, consider `wireFormat: HH:mm` for an existing time codec only when the server requires that exact format. A null result requires its own `rejectNullEncoding` policy. Run `dart run fetch_quest check-cache --json` followed by the paths of all manifests sharing a store and inspect `comparedTypes` as well as `issues`. After regeneration, use `ResponseDecodingException.fieldPath` to locate a failing response, including aliases and list indices. Keep raw values and nested causes private.

With core 1.0.2 or later, pass `--expect-type Book` to `check-cache` for each reviewed shared type. For sparse mocks, run `dart run fetch_quest check-fixture --config lib/api.fetch_quest.yaml --operation GetBook --input test/reply.json --json` with the project's own files and operation name. Use `--data-only` for the inner map. Check each reported path against the document before editing fixtures. For core 1.0.3 or later, include `--check-wire-formats` for declared `HH:mm` mappings and review `missingReasons` in failed cache checks. Keep a real decoder test for scalar values.

For an ISO-8601 `Instant` scalar, a mapping in `lib/scalars.yaml` can look like this. Adapt the codec to the server's actual format.

```yaml
scalars:
  Instant:
    type: DateTime
    import: codecs.dart
    fromJsonFunctionName: readInstant
    toJsonFunctionName: writeInstant
    rejectNullEncoding: true
```

In `lib/codecs.dart` provide `DateTime readInstant(String text) => DateTime.parse(text);` and `String writeInstant(DateTime value) => value.toUtc().toIso8601String();` for a server that accepts UTC timestamps. The null guard rejects supplying a value whose encoder returns null. Deliberate null and omission remain separate choices.
