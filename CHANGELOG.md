## 1.0.4

- [Compare selected outputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-selected-outputs) with `compare-operations --compare-outputs`. See breaking changes and warnings for field removal, list and element nullability, response types, enum values and concrete variants. Use `--github-actions` for CI annotations.
- `--compare-defaults` now detects changed defaults on omitted field arguments. Reports use response aliases and fragment paths without displaying argument values.
- Diagnose exported SDL containing built-in introspection types and [check GraphQL alongside other generators](https://github.com/glynskyi/fetch_quest/blob/main/doc/build_runner.md#check-a-project-with-other-generators). Existing generated clients and builder 1.0.0 work unchanged.

## 1.0.3

- Check declared `HH:mm` values in mock responses with [`check-fixture --check-wire-formats`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#check-a-mock-response). Find invalid hours, minutes and formats by response path without loading app codecs.
- Detect changed defaults on variables and nested input fields with [`compare-operations --compare-defaults`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-operation-inputs). Reports list affected paths without exposing values.
- `check-cache --expect-type` explains missing coverage. Validation errors for implementation-only deprecations now show the CLI option alongside the manifest and Dart settings.
- Expand the [interoperability checks](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) to 500 public schemas. Existing clients and builder 1.0.0 work unchanged.

## 1.0.2

- [Compare operation inputs](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-operation-inputs) with `compare-operations`. Identify changed variables and nested input fields by operation, even when the request document is unchanged.
- [Check a fixture](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#check-a-mock-response) with `check-fixture`. Get every missing response path in one run, including aliases, list indices and union variants. Reuse `FetchQuestProject.inspect()` for offline Dart tests.
- Require specific shared cache types with `check-cache --expect-type Book`. JSON reports include the names compared and any missing expectations.
- The shorter Codex and Claude Code prompt sets up the skill across the project and records how to use it for subsequent GraphQL changes. Existing generated code and builder 1.0.0 remain compatible.

## 1.0.1

- After regeneration, `ResponseDecodingException` identifies the failing field by alias and zero-based list index, for example `books[2].authors[0].name`. The client preserves the cause and raw result. [Diagnose a sparse response](https://github.com/glynskyi/fetch_quest/blob/main/doc/compatibility.md#upgrade-from-100).
- [Validate custom time codecs](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#check-a-custom-time-codec) with `wireFormat: HH:mm`. Distinguish invalid hours, minutes, format and precision without printing the input.
- [Compare cache keys](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-readers-and-writers) with `check-cache` before merging changes to queries, mutations and subscriptions. One check covers multiple manifests sharing a store.
- Copy the new Codex or Claude Code setup prompt from the README to install the project skill and test one query. Builder 1.0.0 remains compatible.

## 1.0.0

- **Regenerate and check callers.** The generator reserves Dart’s `main` entry point and allocates names deterministically across input file orders. Decoded lists and raw JSON containers are immutable. GraphQL Int accepts integral JSON numbers in range on VM, JS and Wasm.
- **Check nullable fields in mocks, cache entries and server events.** A guaranteed selection must have a response key even when its value is null. Missing keys now fail decoding before a malformed response can enter a cache. Conditional omissions remain valid.
- Check SDL directive arguments, locations, required values and repeatability. Use `validate --all-errors --json` for a v2 report with the first error per independent operation. The default v1 format remains available.
- [Compare document hashes and key coverage](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#compare-request-documents) with `--operation-hashes` and `--cache-origins`. Review opt-outs with `--fail-on-disabled-cache-key` and `--allow-disabled-cache-key`.
- Closing a client suppresses queued stream events. Check `isClosed` before applying a delayed result.
- Use [builder 1.0.0](https://pub.dev/packages/fetch_quest_builder/versions/1.0.0) for build_runner. See [the upgrade guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/compatibility.md), [100 additional public schemas](https://github.com/glynskyi/fetch_quest/blob/main/doc/more-schemas.md) and [Claude Code and Codex setup](https://github.com/glynskyi/fetch_quest/blob/main/doc/agent-setup.md).

## 0.0.31

- [See which requests still need a cache key](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#find-operations-by-cache-key). `validate --cache-operations` now counts missing paths and conflicting selections per query, mutation and subscription. In Dart, `onCacheKeyCoverage` exposes the result for each path.
- Use `--fail-on-deprecated-cache-key` in CI to reject deprecated keys independently of selection errors and custom ID advice. [Try the product interface example](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#replace-a-deprecated-interface-key).
- [Check partial union reads with graphql and Ferry](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#check-what-each-union-reader-needs). The new example covers stale values, direct store misses and refreshing after a key change.
- Use [fetch_quest_builder 0.0.25](https://pub.dev/packages/fetch_quest_builder/versions/0.0.25) for build_runner.

## 0.0.30

- [Find every operation affected by a cache key](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#find-operations-by-cache-key) with `validate --cache-operations` or the Dart `onCacheKeyUsage` callback. Review queries, mutations and subscriptions together, including keys already selected and explicit opt-outs.
- Cache advice now points to the schema field and identifies deprecated IDs. The audit also reports deprecated keys in the active policy, even when automatic insertion clears the missing selections. Validation metadata warnings shorten unsafe paths in text and JSON.
- Add `--fail-on-cache-advice` to CI to require review of missing custom scalar IDs. The existing `--fail-on-cache-risk` check keeps its behavior.
- [Try the union example](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#review-both-sides-of-a-union-update) and use [fetch_quest_builder 0.0.24](https://pub.dev/packages/fetch_quest_builder/versions/0.0.24) for build_runner.

## 0.0.29

- Point cache findings at the selection that needs the field when operations merge conditional branches. Redact unsafe schema paths in successful JSON metadata warnings as well as errors.
- [Review custom scalar IDs](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#review-custom-scalar-ids) with `validate --audit-cache` or the Dart `onCacheKeyAdvice` callback. Advice is separate from required keys and leaves generated requests and existing CI exit codes unchanged.
- Use `validate --group-cache` to see counts, conflicts and up to three source locations per type and field, in text or JSON.
- [Roll out a key policy](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md#roll-out-a-custom-scalar-id) across readers and writers. The graphql and Ferry examples cover stale reads, a network refresh and a legacy writer. Use [fetch_quest_builder 0.0.23](https://pub.dev/packages/fetch_quest_builder/versions/0.0.23) for build_runner.

## 0.0.28

- [Audit cache selections](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#audit-cache-selections) with `validate --audit-cache`. See missing type names and entity keys by operation, response path and source location. Use `--fail-on-cache-risk` in CI.
- [Add cache keys](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md) to generated requests with `--add-cache-keys` or `add_cache_keys: true`. Choose custom keys per object type. Your Dart response fields stay the same. Use [fetch_quest_builder 0.0.22](https://pub.dev/packages/fetch_quest_builder/versions/0.0.22) for build_runner.
- [End a WebSocket session](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#end-a-shared-session) with `await transport.close()`. Closing just one client leaves other clients subscribed.

## 0.0.27

- Reuse an existing [normalized cache](https://github.com/glynskyi/fetch_quest/blob/main/doc/cache.md) from graphql or Ferry. `executeCached` reads queries, sends mutations once and writes decoded data from successful responses.
- Set `shareConnection: true` to [multiplex WebSocket subscriptions](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md#share-one-websocket) on a single transport. Listeners share authentication and reconnect attempts while keeping independent cancellation and results.
- Run [`fetch-schema`](https://github.com/glynskyi/fetch_quest/blob/main/doc/fetch-schema.md) with environment-based authentication to download and validate an introspection snapshot for offline generation. Use [fetch_quest_builder 0.0.21](https://pub.dev/packages/fetch_quest_builder/versions/0.0.21) for build_runner.

## 0.0.26

- [Delayed mutation recovery](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#schedule-one-delayed-read) requires the same `GraphQLClient` instance that sent the mutation. Listening with another client reports a `StateError` without using the original client's read. Closing the original client revokes the read, discards queued replies and preserves the write outcome if sign-out interrupts immediate recovery.
- Run the [account-switch example](https://github.com/glynskyi/fetch_quest/blob/main/example/delayed_read.dart) to keep partial and rate-limited reads pending, display the second delay and handle late credentials. A recovery query never replays the edit.
- The [nullable time example](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#patch-a-nullable-time) combines `TimeAdapter` with `rejectNullEncoding` to distinguish omitted fields, explicit clears and invalid clock values.
- The [public API checks](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) report required requests and optional metadata separately, including suppressed reads and cached fallbacks. Use [fetch_quest_builder 0.0.20](https://pub.dev/packages/fetch_quest_builder/versions/0.0.20) for build_runner.

## 0.0.25

- [Check an uncertain edit once after a delay](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#schedule-one-delayed-read) with `MutationOutcome.recoverAfterBackoff`. A positive `Retry-After` takes precedence over your fallback for HTTP 429. Cancel on sign-out without repeating the mutation.
- Recognize mixed-case `Content-Type` keys from injected HTTP clients. Non-2xx responses require a single valid GraphQL response media type to be decoded as GraphQL.
- [Check scalar baselines per manifest](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#keep-a-baseline-per-manifest) while emitting shared GitHub annotations once. Use [fetch_quest_builder 0.0.19](https://pub.dev/packages/fetch_quest_builder/versions/0.0.19) for build_runner.

## 0.0.24

- Read a server's [`Retry-After` delay](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#check-when-the-server-suggests-trying-again) as a nullable `Duration` on results and exceptions. `mapData` preserves it and result equality includes it.
- The [mutation reconciliation helper](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#can-i-submit-the-edit-again) now skips the immediate read on HTTP 429 or a positive retry delay. An ambiguous write then returns `MutationState.uncertain` with no read. The client never retries a write.
- Keep [GitHub annotations](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md) separate when unrelated absolute mapping paths shorten to the same filename. Grouped version 1 reports can mark a verified root-level filename with `mappingFileIsRelative`. The copied annotation helper now uses a primary constructor for strict Dart projects.
- Count HTTP 429 responses separately in the public API checks. Use [fetch_quest_builder 0.0.18](https://pub.dev/packages/fetch_quest_builder/versions/0.0.18) for build_runner.

## 0.0.23

- Read [`GraphQLTransportException.failureKind`](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#classify-a-transport-failure) to distinguish timeouts, native socket and TLS failures, generic HTTP client errors and other failures. The public API suite reports these categories without logging raw request errors.
- [Combine grouped audits](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md#combine-manifests-that-share-a-mapping) from multiple manifests into one GitHub annotation per shared scalar key. The highest severity wins. Both CI helper scripts pass `prefer_final_locals` when copied into a project.
- Verify that editing a shared scalar guard makes both dependent clients stale while an independent client stays current. Use [fetch_quest_builder 0.0.17](https://pub.dev/packages/fetch_quest_builder/versions/0.0.17) for build_runner.

## 0.0.22

- Jump from plain-text scalar audit warnings to the mapping YAML key. Both detailed and grouped warnings include the file, line and column when available.
- [Annotate scalar risks in GitHub Actions](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalar-annotations.md) with one warning or error per mapping. The [path baseline](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#compare-scalar-findings-in-ci) stays stable when a key moves.
- Write large JSON validation reports in UTF-8 chunks. Detailed audits still retain the findings until validation succeeds, but no longer build a second list of JSON objects or one large string. The version 1 format is unchanged.
- Verify that a cancelled subscription cannot retry or interrupt the [replacement session](https://github.com/glynskyi/fetch_quest/blob/main/doc/subscriptions.md) if its credential lookup fails late.
- For build_runner, use [fetch_quest_builder 0.0.16](https://pub.dev/packages/fetch_quest_builder/versions/0.0.16).

## 0.0.21

- Jump from a [scalar audit](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#json-validation-report) to the YAML key to review. Detailed and grouped JSON reports include the file, line and column when available. Absolute mapping paths are shortened to filenames. In Dart, use `FetchQuestProject.scalarMappingLocation(name)`.
- Find obsolete mappings with [`undeclaredScalar`](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md#find-an-obsolete-scalar-mapping). Invalid codec settings point to the setting key without printing the configured value.
- Try [switching accounts while a token lookup is pending](https://github.com/glynskyi/fetch_quest/blob/main/example/session_switch.dart). A new loopback test verifies that the old lookup cannot open a socket after cancellation.
- The [public API suite](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) tracks optional introspection metadata and identifies the request that caused later checks to be suppressed.
- For build_runner, use [fetch_quest_builder 0.0.15](https://pub.dev/packages/fetch_quest_builder/versions/0.0.15).

## 0.0.20

- Read [validation errors in CI](https://github.com/glynskyi/fetch_quest/blob/main/doc/validation.md) with `validate --json`. Failed reports include a stable code and, when available, the file, line, column and GraphQL owner. Locations in converted SDL are marked explicitly. The error object excludes source snippets and literal values.
- [Compare scalar findings by operation and path](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#compare-scalar-findings-in-ci) to catch a field gaining a risk even when the total stays the same.
- The [public API checks](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) continue independent cases after an upstream failure and distinguish fresh results from cached snapshots.
- For build_runner, use [fetch_quest_builder 0.0.14](https://pub.dev/packages/fetch_quest_builder/versions/0.0.14).

## 0.0.19

- Find invalid enum defaults by argument, input field or operation variable in SDL and introspection snapshots. A quoted enum member such as `"HTML"` now comes with an unquoted correction. Nested diagnostics include list indices.
- Send UTF-8 GraphQL requests with `Content-Type: application/json` by default for endpoints that reject charset parameters. Explicit header overrides still take precedence.
- Run [`validate --group-scalars --json`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#json-validation-report) for a versioned CI report with counts and example paths per scalar. Use `--audit-scalars --json` for every finding.
- Try the [nullable input example](https://github.com/glynskyi/fetch_quest/tree/main/example/patch) against equivalent SDL and JSON schemas. The [public API suite](https://github.com/glynskyi/fetch_quest/blob/main/doc/public-apis.md) now checks 100 distinct schemas.
- For build_runner, use [fetch_quest_builder 0.0.13](https://pub.dev/packages/fetch_quest_builder/versions/0.0.13).

## 0.0.18

- Run [`validate --audit-scalars`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#audit-nullable-inputs) to find nullable inputs where a failed conversion could send null. Each finding names the scalar and shows an example path from an operation variable. Use `--fail-on-scalar-risk` to enforce the check in CI.
- Collect structured `ScalarEncodingRisk` records in Dart through `onScalarRisk` on `validate`, `validateSources` and `FetchQuestProject.validate`.
- Check a corrected mutation on the same client after an encoding failure. Compare the JSON and serialization time for 512 nested patches in the [scalar benchmark](https://github.com/glynskyi/fetch_quest/tree/main/benchmark).
- For build_runner, use [fetch_quest_builder 0.0.12](https://pub.dev/packages/fetch_quest_builder/versions/0.0.12).

## 0.0.17

- Find the failing scalar in a batch update. Generated encoders now throw `ScalarEncodingException` with the GraphQL scalar name, a path such as `UpdateShows.$shows[1].capacity` and the original cause if the codec threw. The client exposes this exception through `GraphQLProtocolException.cause` before sending.
- Set [`rejectNullEncoding: true`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#prevent-accidental-clears) on a scalar to prevent a failed conversion from clearing a nullable field. Explicit null and omission still work. Regenerate to apply these checks.
- Use [account-specific calendar keys](https://github.com/glynskyi/fetch_quest/blob/main/example/temporal/adapted.dart) with timestamp-based models and [cancel a subscription at sign-out](https://github.com/glynskyi/fetch_quest/blob/main/example/recovery.dart) while a snapshot is pending.
- For build_runner, use [fetch_quest_builder 0.0.11](https://pub.dev/packages/fetch_quest_builder/versions/0.0.11).

## 0.0.16

- Generate sealed Dart choices for [OneOf inputs](https://github.com/glynskyi/fetch_quest/blob/main/README.md#oneof-inputs). Validate schema definitions, defaults, input literals and variable types, including choices nested in lists.
- Use local introspection JSON in the CLI and builder. [Import a snapshot](https://github.com/glynskyi/fetch_quest/blob/main/README.md#import-a-schema) with `import-schema`, check it in CI with `--check`, or call `importIntrospection` from Dart. The converter reports missing metadata.
- Reject null output from a custom scalar encoder in a non-null position, including OneOf members and required list elements.
- Trace empty types to their references and find the compatibility option for deprecated implementations in the diagnostic. Disable automatic HTTP redirects and suggest checking the endpoint when a redirect status is available.
- Check identity and revision in the [write recovery example](https://github.com/glynskyi/fetch_quest/blob/main/example/mutation_outcome.dart). Exercise partial event recovery, account-specific calendar keys and equality on large nested lists.
- For build_runner, use [fetch_quest_builder 0.0.10](https://pub.dev/packages/fetch_quest_builder/versions/0.0.10).

## 0.0.15

- Compare generated results, inputs and operations [by their contents](https://github.com/glynskyi/fetch_quest/blob/main/README.md#compare-results-and-operations). Operations of the same type compare their Dart inputs. Custom scalar classes supply their own equality. Use operations as map keys or compare them in tests. Regenerate your clients to get this.
- `Optional`, `GraphQLResult` and `GraphQLError` compare by their contents too. Add `.distinct()` to `watchQuery` to skip a refresh that changes nothing. `subscribeWithSnapshot` now recognizes an unchanged generated result as equal state.
- Compare decoded JSON in your own scalar classes with `deepEquals` and `deepHash`.
- Constant sets and constant map keys can no longer contain generated objects or `Optional` values, because Dart does not allow objects with their own `==` there. Leave out `const` for those collections.
- [Check an uncertain write](https://github.com/glynskyi/fetch_quest/blob/main/doc/http.md#can-i-submit-the-edit-again) with `reconcileMutation`. A lost reply can trigger one query with its own deadline. Inspect both attempts and distinguish direct confirmation from a matching read. The helper never repeats the mutation.
- Generate `GraphQLMutation<T>` for mutations with the CLI or [fetch_quest_builder 0.0.9](https://pub.dev/packages/fetch_quest_builder/versions/0.0.9). Regenerate to use the new helper. Existing calls to `execute` still work.
- Keep existing calendar models with [`DateAdapter` and `TimeAdapter`](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#keep-your-calendar-models). Validate calendar fields before Dart can normalize invalid dates or times.
- Follow the [ride example](https://github.com/glynskyi/fetch_quest/blob/main/example/recovery.dart) through a quiet reconnect, a delayed snapshot, timestamp ties and missing readings. A loopback integration test checks the HTTP and WebSocket traffic through cancellation.

## 0.0.14

- Combine a generated subscription and query with [`subscribeWithSnapshot`](https://github.com/glynskyi/fetch_quest/blob/main/example/recovery.dart). Fetch on startup and after reconnects, and use your own timestamps or revisions to keep newer values.
- Map [strict dates and times](https://github.com/glynskyi/fetch_quest/blob/main/doc/scalars.md#strict-dates-and-times) with the optional `package:fetch_quest/temporal.dart` codecs. Invalid calendar dates and out-of-range times fail validation.
- See how to [check an uncertain mutation](https://github.com/glynskyi/fetch_quest/blob/main/example/mutation_outcome.dart) with one bounded read without submitting the write twice.
- Use [custom directives](https://github.com/glynskyi/fetch_quest/blob/main/README.md#custom-directives) declared in your schema, such as Shopify's `@inContext` and Hasura's `@cached`. They work on operations, fields, fragments and variable definitions. The compiler checks their locations, arguments, variables and repeated uses.
- Validation points to the exact position of an undeclared, misplaced or repeated directive. `@defer` and `@stream` remain unsupported even if the schema declares them, because the client expects a single response.
- Fix string literals that reached the server with different text. A block string with text on its opening line lost characters when the next lines were indented, so `"""Dear team,` could arrive as `ar team,`. An escaped backslash followed by `u0041` became `A`. Regenerate clients that use such literals.
- Reject conflicting fields in fragments for types that can never match, and between an interface and an unrelated type. These queries passed validation, but GraphQL servers refuse them. Use distinct aliases.
- Read tokens directly from the source string to speed up large schema parsing. Bound field merging for deep fragment chains and wide interface selections.
- For build_runner, use [fetch_quest_builder 0.0.8](https://pub.dev/packages/fetch_quest_builder/versions/0.0.8) with this release.

## 0.0.13

- Use [`GraphQLClient.watchQuery`](https://github.com/glynskyi/fetch_quest/blob/main/example/watch_query.dart) to fetch a snapshot and refresh it on stream events. Signals received during a read queue one follow-up request. Each read has its own timeout. Canceling the listener signals the transport to stop.
- Generate `GraphQLQuery<T>` for queries with the CLI or [fetch_quest_builder 0.0.7](https://pub.dev/packages/fetch_quest_builder/versions/0.0.7). Queries still work with `execute`. Dart rejects generated mutations passed to `watchQuery`.
- Follow a [GitHub pull request](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md#refresh-a-pull-request-when-an-event-arrives) with GitHub CLI event notifications or run a native [GraphQL subscription to live Oslo transit updates](https://github.com/glynskyi/fetch_quest/tree/main/example/live_subscription).

## 0.0.12

- Generate a client from the full [GitHub GraphQL schema](https://github.com/glynskyi/fetch_quest/blob/main/doc/github.md) and run read-only queries with `gh`. The optional `--allow-deprecated-implementations` flag permits a deprecated implementation of an active interface field. Strict checking remains the default.
- Connect an existing streaming client with [`GraphQLSubscriptionTransport.fromCallback`](https://github.com/glynskyi/fetch_quest/blob/main/example/adapter.dart). Report each queued send with `onQueued()`. Only repeat sends trigger the listener's `onResubscribe`.
- Use a generated query and subscription to [refresh independently timed readings](https://github.com/glynskyi/fetch_quest/blob/main/example/readings.dart). The example merges each field separately, including when a delayed query contains both older and newer values.
- [Run both generators in one build](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#run-both-generators-in-one-build) with [fetch_quest_builder 0.0.6](https://pub.dev/packages/fetch_quest_builder/versions/0.0.6) and `graphql_codegen`. The integration test checks query decoding and compares mutation variables for omitted fields, nulls and empty lists.

## 0.0.11

- Pass `onResubscribe` to `GraphQLClient.subscribe` or `subscribeRaw` to refresh one listener after a reconnect. The transport-wide observer still runs first. Custom subscription transports can signal a repeat send with `GraphQLRequest.notifyResubscribed()`.
- Run the [offline reconciliation example](https://github.com/glynskyi/fetch_quest/blob/main/example/reconcile.dart) to recover a missed update on a quiet stream. It uses server revisions to ignore old data and discards results after cancellation.
- Try [migrating one operation at a time](https://github.com/glynskyi/fetch_quest/blob/main/example/migration.dart). The example keeps useful partial data for a preview, checks edits strictly and distinguishes omitted fields from explicit nulls.
- Pair with [fetch_quest_builder 0.0.5](https://pub.dev/packages/fetch_quest_builder/versions/0.0.5). Both workflows now test recovery from missing output, CRLF line endings and UTF-8 byte order marks.

## 0.0.10

- Fix schema exclusion and duplicate operations when a custom `FetchQuestProject.load` finder returns paths with `./`, repeated separators or Windows backslashes. Absolute paths and parent segments produce a configuration error.
- Get separate missing and stale diagnostics from `generate --check`. The CLI identifies the first differing line or a CRLF-only change without printing the source. It also detects a UTF-8 byte order mark. Unchanged generation reports that the file is up to date.
- Run the [offline mutation example](https://github.com/glynskyi/fetch_quest/blob/main/example/mutation_outcome.dart) to distinguish a failure before sending from an uncertain write after handoff.
- Use [fetch_quest_builder 0.0.4](https://pub.dev/packages/fetch_quest_builder/versions/0.0.4) for build_runner. Both workflows now test recovery from a previous generator's output with unchanged inputs.

## 0.0.9

- Updated the pub.dev description to highlight the GraphQL HTTP client and WebSocket subscription streams.
- Paired a GraphQL query with its generated Dart call in the README and added expected output for the offline examples. The API, generated code and runtime behavior are unchanged.

## 0.0.8

- Read `statusCode` on results and exceptions after the HTTP client receives response headers. Mapping data, strict reads, decoding failures and interrupted response bodies retain the status.
- Use `WebSocketSubscriptionTransport.onResubscribe` to refresh a quiet feed when the client queues another subscription after a disconnect. The callback skips the initial send. It does not guarantee delivery or replay.
- Keep conditional `__typename` selections separate from the generated discriminator, including through shared fragments.
- Regenerate models to check signed 32-bit `Int` and finite `Float` values in variables, nested inputs and responses. Out-of-range numbers now fail encoding or decoding. Custom scalar mappings retain their own rules.
- Get operation, named fragment and document counts from CLI validation or the `ValidationSummary` returned by `validate`, `validateSources` and `FetchQuestProject.validate`.
- Pair the CLI with [fetch_quest_builder 0.0.3](https://pub.dev/packages/fetch_quest_builder) for the same checks in build_runner. The README now starts with an offline example and links to the validation and transport guides.

## 0.0.7

- Read `GraphQLResult.dataOrThrow` for operations that require complete data. A `GraphQLResponseException` retains the original result. Typed decoding failures expose the parsed response through `GraphQLProtocolException.rawResult`.
- Track failures before sending, while waiting for a response and after receiving one with `requestStage`. Both timed and untimed HTTP requests now go through `Client.send`. Subscription variable encoding failures arrive on the stream.
- Omit null patch values with `Optional.ifNotNull` and serialize generated enums with `jsonEncode`, including preserved unknown values.
- Generate sorted imports, explicit non-null reads and Dart 3.14 constructors. Suppress naming lints only where the schema requires it.
- Allow a single GraphQL error object on a WebSocket `error` frame with `allowSingleError: true`. Strict list validation remains the default.

## 0.0.6

- Configure a complete GraphQL library in one `*.fetch_quest.yaml` manifest. Both `validate` and `generate` accept `--config`. Use `generate --check` to verify committed output without changing it.
- Use the optional [fetch_quest_builder](https://pub.dev/packages/fetch_quest_builder) development dependency to generate the same Dart library in a build or watch session. The CLI and runtime remain independent of `build_runner`.
- Resolve overlapping operation globs in filename order, include shared fragments once and track the schema, custom scalar mapping and enum policy together.

## 0.0.5

- Keep a subscription running through repeated transient disconnects with `repeatLastReconnectDelay`. Finite schedules remain the default. Resubscription does not replay missed events.
- Transform non-null response data with `GraphQLResult.mapData` while retaining all errors and extensions. Use `isPartial` to identify results containing both data and errors.
- Reuse schema argument indexes and sorted variant lists across operations. Write nested GraphQL selections into one buffer. The compiler uses `ktx` 2.0 for indexing and mapping collections.
- Add a [partial data example](https://github.com/glynskyi/fetch_quest/blob/main/example/partial_data.dart) and a result mapping benchmark. Update Framecast to vicodin 2.0.0 and ktx 2.0.1.

## 0.0.4

- Check native WebSocket connections with `pingInterval`. Restore a subscription's reconnect schedule after a stable connection with `resetRetriesAfter`. Both options are off by default.
- Read fresh headers before each HTTP operation with `requestHeaders`. Set a client-wide `requestTimeout` or override it with `timeout` on a typed or raw operation. Custom transports can observe `GraphQLRequest.abortTrigger`.
- Use `GraphQLTransportException.timeoutPhase` to distinguish a deadline that expired before the POST from one that expired after calling the HTTP client.
- Reduce work in the compiler when merging selections and allocating Dart identifiers. Both benchmark workloads generate the same output as 0.0.3.
- Add an offline [authentication example](https://github.com/glynskyi/fetch_quest/blob/main/example/authenticated.dart) and a [Flutter example](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) chart of GraphQL union results using ktx 2.0.

## 0.0.3

- Generate shared read-only fragment interfaces, including nested objects and lists. Operations with unconditional spreads can reuse a typed mapper.
- Add `--unknown-enums preserve` and `UnknownEnumPolicy.preserve` for forward-compatible enum decoding. The existing strict policy stays the default.
- Support native WebSocket upgrade headers and finite, opt-in reconnect delays. Refresh credentials before each attempt and cancel pending retries when a listener stops.
- Validate built-in schema directive arguments, locations and duplicate uses. Schemas that explicitly set a null deprecation reason must omit the argument or provide a string.
- Add runnable fragment and enum examples and a link to the live Flutter example on GitHub.

## 0.0.2

- Lower the Flutter minimum to 3.50.0. The Dart minimum stays at 3.14.0.
- Validate SDL extensions, interface contracts, possible fragment spreads, subscription roots and nested response shapes.
- Generate sealed response classes for interfaces and unions. Select a collision-safe type discriminator and preserve unrecognized variants. Support conditional fields and fragments with `@skip` and `@include`.
- Configure custom scalar codecs with `--scalars` or `ScalarMapping`, including Dart extension types, nested lists and nullable inputs.
- Execute typed and raw subscriptions over `graphql-transport-ws` or an injected stream transport. Support connection parameters, timeouts and cancellation.
- Add an offline catalog example and separate emission benchmarks.

## 0.0.1

- Require Dart 3.14 and Flutter 3.50.4 or later.
- Validate named GraphQL queries and mutations against local schema SDL.
- Generate typed Dart operation constructors, response models, input objects and enums with correct list and item nullability.
- Share fragments across files and preserve omitted, null and defaulted inputs.
- Execute generated operations and raw GraphQL text over HTTP, including partial responses with errors.
- Check generated libraries for stale output with the CLI and measure validation, generation and decoding with a standalone benchmark.
