## 1.0.0

- Generate with [Fetch Quest 1.0](https://pub.dev/packages/fetch_quest/versions/1.0.0). The builder accepts core `^1.0.0` and supports build 4 and 5.
- Regenerate checked-in files and analyze callers. Generated code reserves `main`, requires unconditional nullable keys and freezes decoded lists. Fix incomplete response fixtures and review [the compatibility guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/compatibility.md).
- Check the same manifest with `validate --all-errors` or `validate --cache-origins --operation-hashes` before generating.

## 0.0.25

- Generate with Fetch Quest 0.0.31. Run `validate --cache-operations` on your builder manifest to see missing paths and conflicts by operation.
- Add [`--fail-on-deprecated-cache-key`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#enforce-cache-policy-in-ci) to CI to reject deprecated keys, including shared IDs inserted automatically.

## 0.0.24

- Generate with Fetch Quest 0.0.30. Check the same manifest with `validate --cache-operations` to review affected readers, writers and deprecated cache keys.
- Use [`--fail-on-cache-advice`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#enforce-cache-policy-in-ci) in CI to flag unresolved custom ID advice independently of missing required selections.

## 0.0.23

- Generate with Fetch Quest 0.0.29. Run `validate --group-cache` against the builder manifest to review custom scalar IDs, missing selections and alias conflicts before rebuilding.
- [Check the same key policy on both reads and writes](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#roll-out-a-custom-scalar-id) when sharing a normalized cache.

## 0.0.22

- Use Fetch Quest 0.0.28. Set `add_cache_keys: true` to include missing type names and entity keys in generated operations. Override individual object keys with `cache_keys`.
- Check selections with [`validate --audit-cache`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#audit-cache-selections) using the same manifest as the builder.

## 0.0.21

- Generate clients with Fetch Quest 0.0.27. Use an existing normalized cache or share a WebSocket across subscriptions.
- Run [`fetch-schema`](https://github.com/glynskyi/fetch_quest/blob/main/doc/fetch-schema.md) before the build to refresh a local introspection snapshot. Generation remains offline.

## 0.0.20

- Generate clients with Fetch Quest 0.0.26. Keep the original client for [delayed recovery](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#schedule-one-delayed-read) and close it on sign-out.
- Use the [nullable time mapping](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#patch-a-nullable-time) to validate clock values and preserve explicit clears in generated patches.

## 0.0.19

- Use Fetch Quest 0.0.25 for generation and runtime support. Generated clients can schedule a cancellable query after a rate-limited edit.
- Follow the [multi-manifest CI example](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#keep-a-baseline-per-manifest) to detect scalar risks moving between clients that share a mapping.

## 0.0.18

- Use Fetch Quest 0.0.24 for generation and runtime support. Its [scalar audit helper](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md) keeps unrelated mappings separate when their filenames match. Generated clients can inspect HTTP retry delays.

## 0.0.17

- Use Fetch Quest 0.0.23. [Combine several manifests](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#combine-manifests-that-share-a-mapping) in CI to annotate each shared mapping once.
- Exercise changes to `rejectNullEncoding` with two manifests sharing a mapping and a third using a separate file. Both build_runner and CLI freshness checks preserve existing output.

## 0.0.16

- Use Fetch Quest 0.0.22. Run `validate --group-scalars` with the builder manifest to locate affected YAML keys in the terminal.
- Use the [GitHub Actions example](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md) to annotate the same mappings in CI.

## 0.0.15

- Use Fetch Quest 0.0.21. Build errors now point to the YAML key for an undeclared custom scalar or an invalid codec setting.
- Run [`validate --group-scalars --json`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#json-validation-report) with your manifest to locate the mapping behind each group of nullable inputs.

## 0.0.14

- Use Fetch Quest 0.0.20. Run [`validate --json`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md) on the same manifest to collect error codes and locations before a build.
- Verify that a malformed enum in a nested variable default identifies the operation file, line, variable and list indices in the build log and produces no new library.

## 0.0.13

- Use Fetch Quest 0.0.19. A quoted enum default now identifies its owner and suggests the unquoted member in build errors. Invalid schemas produce no new Dart output.
- Run [`validate --group-scalars --json`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#json-validation-report) against the same manifest for a machine-readable audit before building.

## 0.0.12

- Use Fetch Quest 0.0.18. Run the [nullable scalar audit](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#audit-nullable-inputs) against the same manifest you build. Audit flags belong to the CLI.
- Verify that toggling only `rejectNullEncoding` in either direction marks affected output stale. Both freshness commands leave the file untouched, and rebuilding after restoring the setting reproduces the original bytes.

## 0.0.11

- Generate path-aware scalar encoding errors with Fetch Quest 0.0.17. Set [`rejectNullEncoding: true`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#prevent-accidental-clears) in the shared scalar mapping to protect nullable fields from accidental clears.
- Verify that changing only `isOneOf` in an introspection snapshot triggers regeneration. Both check commands report stale output without writing files.

## 0.0.10

- Generate sealed Dart models for GraphQL `@oneOf` inputs with Fetch Quest 0.0.16. The [example](https://github.com/glynskyi/fetch_quest/tree/main/packages/fetch_quest_builder/example) looks up a book by ID or ISBN.
- Set `schema` to a local introspection `.json` file in the existing manifest. The builder tracks the snapshot and reports missing metadata. The CLI reads the same input.

## 0.0.9

- Regenerate for [value equality](https://github.com/glynskyi/fetch_quest/blob/main/README.md#compare-results-and-operations) on operations, inputs and result models. Use ordinary sets and map keys for generated objects because Dart disallows custom equality in constant collections.

- Generate `GraphQLMutation<T>` for mutations with Fetch Quest 0.0.15. Use a generated mutation and query together with [`reconcileMutation`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#can-i-submit-the-edit-again). Both still work with `execute`.
- Use the existing scalar manifest to map [app-owned calendar types](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#keep-your-calendar-models) through strict date and time adapters.

## 0.0.8

- Generate with Fetch Quest 0.0.14. Both workflows validate schema-defined directives, preserve escaped and multiline string values, and check conflicting fields across fragments.
- Configure [strict date and time codecs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#strict-dates-and-times) in the scalar manifest using `package:fetch_quest/temporal.dart`.

## 0.0.7

- Use Fetch Quest 0.0.13 to generate queries that implement `GraphQLQuery<T>`. Pass a query to [`watchQuery`](https://github.com/glynskyi/fetch_quest/blob/main/example/watch_query.dart) to refresh on stream events, or use `execute` for one read. Generated mutations and subscriptions keep their existing interfaces.

## 0.0.6

- Support `allow_deprecated_implementations: true` in the manifest for schemas such as [GitHub's public SDL](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md). By default the builder rejects deprecation of an active interface field.
- Use Fetch Quest 0.0.12 for the compiler and runtime. Existing generated subscriptions work with the new callback transport.
- [Run Fetch Quest and graphql_codegen together](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#run-both-generators-in-one-build). The integration test builds both libraries from one schema, checks their outputs and compares query decoding and mutation variables on `build` 4.

## 0.0.5

- Use Fetch Quest 0.0.11. Existing generated subscriptions can pass a listener-specific `onResubscribe` callback through the client without regenerating the library.
- Test missing files, CRLF and UTF-8 byte order marks on build 4 and 5. Both freshness checks leave the output untouched, and a normal build restores the expected bytes.
- Expand the [troubleshooting guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md#troubleshoot-stale-output-after-an-upgrade) with the CLI diagnostics for each case.

## 0.0.4

- Use Fetch Quest 0.0.10 for shared manifest loading and generation. The matching CLI identifies a missing file, the first differing line or a line-ending mismatch.
- Verify that both read-only checks detect an older generated library even when the schema and operations are unchanged. Test that a normal build restores the current output on build 4 and 5.

## 0.0.3

- Generate Dart with Fetch Quest 0.0.8. Conditional `__typename` selections use a separate discriminator when needed. Generated models validate GraphQL `Int` and `Float` values in inputs and responses.
- Check alias edits and restores with both build_runner and the CLI on build 4 and 5. The read-only checks detect stale output and leave it unchanged.

## 0.0.2

- Generate Dart with Fetch Quest 0.0.7. Generated libraries use sorted imports, explicit non-null reads and Dart 3.14 constructors.
- Serialize generated enums with `toJson()` and preserve their GraphQL wire names, including unknown values in preserve mode.
- Refresh the example and verify that the CLI and builder generate identical libraries on both supported build APIs.

## 0.0.1

- Generate one typed GraphQL library for each `*.fetch_quest.yaml` manifest using the Fetch Quest compiler.
- Track schemas, operation globs, shared fragments and scalar mappings in incremental builds and watch sessions.
- Support `build` 4.0.11 and 5.x. Include an offline example and CLI parity checks.
