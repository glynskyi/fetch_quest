<img src="https://raw.githubusercontent.com/glynskyi/fetch_quest/main/doc/brand/fetch-quest.webp" alt="Fetch Quest retriever carrying a violet gem" width="116" align="right">

# Fetch Quest Builder

Use `fetch_quest_builder` to include Fetch Quest in an existing Dart or Flutter build. Each `*.fetch_quest.yaml` file generates one standalone Dart library beside it. The [Fetch Quest CLI](https://pub.dev/packages/fetch_quest) also reads the same configuration if you prefer a single command for one library.

For a remote API, [fetch an introspection snapshot](https://github.com/glynskyi/fetch_quest/blob/main/doc/fetch-schema.md) with `dart run fetch_quest fetch-schema` before building. Use the resulting local JSON file as the manifest schema. Watch builds need no endpoint or credentials.

## First build

From the app directory containing `pubspec.yaml`, run the following command with Flutter 3.50.0 or later and Dart 3.14 or later. If the app already has a compatible `build_runner`, omit `dev:build_runner` to keep its constraint.

```sh
flutter pub add 'fetch_quest:^0.0.31' 'dev:fetch_quest_builder:^0.0.25' 'dev:build_runner:^2.16.2+1'
```

Save the schema as `lib/books/schema.graphql`.

```graphql
input BookKey @oneOf { id: ID isbn: String }
type Query { book(key: BookKey!): Book }
type Book { title: String! }
```

Save the operation as `lib/books/operations/get_book.graphql`.

```graphql
query GetBook($key: BookKey!) {
  book(key: $key) { title }
}
```

Create `lib/books/api.fetch_quest.yaml`. Paths start at the app directory, even when the configuration is nested. Use forward slashes on all platforms.

```yaml
schema: lib/books/schema.graphql
operations:
  - 'lib/books/operations/**/*.graphql'
```

Reserve `lib/books/api.fetch_quest.dart` for generated code. [build_runner can replace existing files at declared output paths](https://pub.dev/packages/build_runner/changelog#2160). Choose another configuration filename if the path is already in use.

```sh
dart run build_runner build
dart analyze
```

Import the library in `lib/main.dart` with `import 'books/api.fetch_quest.dart';`. You can now call `client.execute(const GetBook(key: BookKey.id('42')))` on a Fetch Quest client. For continuous generation run `dart run build_runner watch`.

Try the [complete offline example](https://github.com/glynskyi/fetch_quest/tree/main/packages/fetch_quest_builder/example) with `flutter pub get`, `dart run build_runner build` and `dart run example.dart` from its directory. The [builder guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md) covers target sources, filters and workspace builds. The adapter supports both `build` 4.0.11 and 5.x.

## Configuration

If you already use `graphql_codegen`, [run both generators in one build](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#run-both-generators-in-one-build). The tested configuration sends GraphQL files to `graphql_codegen` and the manifest to Fetch Quest. Each writes a separate library, so you can compare Dart models and mutation variables before switching callers.

- Set `schema: lib/books/schema.json` to use a local [introspection snapshot](https://github.com/glynskyi/fetch_quest/blob/main/README.md#import-a-schema). The builder tracks the file, reports missing metadata and generates named constructors for `@oneOf` inputs. No network requests are needed.
- Put shared fragments in files matched by the same `operations` list as their operations. For an independent API, add a second configuration with its own schema and globs. Keep the two sets of operations separate.
- Add `scalars: lib/books/scalars.yaml` to point to a [scalar mapping file](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md). Dart imports inside the mapping resolve from the generated library. Use `package:` imports when sharing mappings across directories.
- To share a normalized cache, set `add_cache_keys: true`. The builder adds missing type names and entity keys to the request while keeping your Dart response fields unchanged. Run `dart run fetch_quest validate --group-cache --cache-operations --config lib/books/api.fetch_quest.yaml` to count missing paths and conflicts per operation. Add `--fail-on-cache-advice` in CI to require review of missing custom scalar IDs or `--fail-on-deprecated-cache-key` to reject deprecated keys. See [custom keys and audit options](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#match-the-stores-key-policy).
- Set `unknown_enums: preserve` to retain unfamiliar response values. The default is `reject`.
- If an implementation deprecates a field that remains active on its interface, set `allow_deprecated_implementations: true` in that manifest. See the [GitHub schema example](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md). The default is `false`.
- No application `build.yaml` is needed for the layout above. For other source directories, merge them into [the target's sources](https://pub.dev/packages/build_config#how-can-i-include-additional-sources-in-my-build). Keep existing entries, including `lib/**`, `pubspec.*` and `$package$`. If you restrict `generate_for`, match the `*.fetch_quest.yaml` files.
- To check committed output without rewriting it, run `dart run build_runner build --only-check` with build_runner 2.16 or later. For a single library, `dart run fetch_quest generate --config lib/books/api.fetch_quest.yaml --check` reports a missing file, the first differing line or a CRLF-only change. See [troubleshooting stale output](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md#troubleshoot-stale-output-after-an-upgrade).

Set [`rejectNullEncoding: true`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#prevent-accidental-clears) on a scalar to fail before sending if its encoder turns a supplied value into null. The builder tracks the mapping file and the schema, including changes to `isOneOf` in introspection JSON. Run `dart run build_runner build --only-check` to detect stale output without overwriting it.

Run `dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --audit-scalars` to [review nullable scalar inputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#audit-nullable-inputs). Warnings point to the YAML key to review. When several clients share a mapping, [combine their reports](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#combine-manifests-that-share-a-mapping) to review that key once. Use `--group-scalars --json` for [GitHub Actions annotations](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md) or `--fail-on-scalar-risk` to fail CI on findings. These CLI flags leave the manifest and generated files untouched.

Run `dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml --json` before the build. The [validation report](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md) includes the error code and location. For `undeclaredScalar`, check the YAML key against your schema. The build log also points to invalid codec settings.

## Instructions for a coding agent

> Find the configuration whose operations include the query. Edit the GraphQL files, configuration or scalar codecs. Leave generated Dart files to the generator. Use the project's existing generation command. If a watcher is running, let it finish and check the result. Run analysis and the affected tests. If the output is missing, check the target's sources and the configuration's package-relative globs before changing build settings.
