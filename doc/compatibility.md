# Fetch Quest 1.0 compatibility

Use core `^1.0.4` and, for build_runner, `fetch_quest_builder: ^1.0.0`. Both
require Flutter 3.50.0 or later with Dart 3.14 or later in the 3.x series.
Even a CLI-only project resolves dependencies through Flutter. The adapter
supports `build >=4.0.11 <6.0.0`. We exercise build_runner 2.16.2+1 and
2.17.2 separately. A project with incompatible builder dependencies can
still [run the CLI](../README.md#quickstart).

## Upgrade from 1.0.3

Core 1.0.4 works with builder 1.0.0 and existing generated clients.
[Output comparison](validation.md#compare-selected-outputs) is opt-in. If
your CI already uses `--compare-defaults`, it can now request review for
omitted field arguments such as `catalog.titles(first:)`. The report still
excludes default values. No changes are needed for comparisons without flags.

## Upgrade from 1.0.2

Existing clients and builder 1.0.0 can use core 1.0.3 without regeneration.
The [default and scalar checks](validation.md#compare-operation-inputs)
are opt-in. Consumers of `check-cache --json` should accept a
`missingReasons` object when an expected type was not compared.

## Upgrade from 1.0.1

Update core to `^1.0.2`. Existing generated libraries and builder 1.0.0 work unchanged.
The new [input and fixture checks](validation.md#compare-operation-inputs) are optional.
For consumers that strictly decode `check-cache --json`, allow the new
`comparedTypeNames` and `missingExpectedTypes` arrays. The `comparedTypes`
field remains an integer. Add `--expect-type` once per type whose coverage
must survive a change in key policy.

## Upgrade from 1.0.0

Upgrade the runtime to `^1.0.1` first. Builder `1.0.0` already accepts it.
Existing 1.0.0 generated clients continue to run. Regenerate to use the
new response diagnostics and commit the new generated sources and lockfile
together. Libraries shipping those sources must require core `^1.0.1`.

Suppose a subscription selects `shelf { label: title }` and returns
`{"shelf":[{"label":"A"},{}]}`. The decoder reports `shelf[1].label`.
If `title` is nullable, a fixture can use `{"label":null}` for the second
entry. A skipped field may be absent. Preserve the actual server response
when diagnosing a missing key and confirm its contract before changing it.

```dart
try {
  await client.execute(operation);
} on GraphQLProtocolException catch (error) {
  if (error.cause case ResponseDecodingException failure) {
    print(failure.fieldPath); // shelf[1].label
    print(failure.path);      // [shelf, 1, label]
  }
  rethrow;
}
```

The same cause is available on stream errors. Direct `decode` and
`fromJson` calls now throw `ResponseDecodingException` (a `FormatException`)
for field failures, including failed casts. Its `missing` flag distinguishes
an absent key from an invalid value. Treat `cause` and `rawResult` as private.
A cache-first read can repair a sparse entry with one network fetch. A
malformed network result must fail before the cache write. Close the client
on sign-out to suppress queued events. See [cache policies](cache.md#choose-a-policy)
and the [session switch example](../example/session_switch.dart).

## Upgrade from 0.0.31

1. Save your old lockfile, manifests, generated files and the responses used
   in tests. Switch core and the optional builder together. Run your old
   generated code against the new runtime **before** regenerating.
2. Run `validate` with each manifest. Fix invalid directive applications.
   The compiler checks argument names, values, missing required arguments,
   location and repeatability in SDL as well as operations. See the
   [coverage matrix](conformance.md) for the exceptions.
3. [Compare generated documents and cache keys](validation.md#compare-request-documents)
   before deploying a new persisted query list. Regenerate on a branch.
   Review the source diff and analyze actual callers. A top-level GraphQL
   name like `main` can now get a numeric suffix in Dart. Real input names
   take priority over generated suffixes. The server still sees `main`.
   Reordering input **files** should preserve generated declarations for
   the same definitions. Adding a name that collides can change a suffix.
4. Replay mocks through both decoders. For `{ book { label: title } }`,
   `{"book":{"label":null}}` is valid when the title is nullable.
   `{"book":{}}` is incomplete. Include the alias in fixtures and WebSocket
   events. If the **parent** is nullable, `{"book":null}` is a valid result.
   Fields behind variable `@include` or `@skip` conditions may be absent.
   Decoders do not evaluate the variables. Multiple conditionally selected
   paths can therefore still be treated as optional.
5. Exercise a cache miss, a cache hit, one write, the UI refresh and sign-out.
   An invalid cached object causes a miss and can be refetched. An incomplete
   network object fails decoding before a successful cache write. Verify
   whether your store needs explicit invalidation. Do not retry an uncertain
   mutation until you have reconciled its effect.
6. Roll back by restoring the lockfile, generated source and caller together.
   Keep the old persisted queries available until deployed clients have
   moved. Invalidate incompatible cache entries on a policy change.

Run `dart run tool/check_upgrade.dart --hosted` in a checkout to exercise
the [upgrade and rollback fixture](../tool/check_upgrade.dart). It checks
the old generated code, regeneration with the same operation sources and the
original dependency set after rollback. For another client library, start with
[one read](migration.md), then test its existing UI notification path.

## Contracts for 1.x

| Surface | What callers can rely on |
| --- | --- |
| Models | The same pinned inputs, options and generator version yield deterministic source. Public constructors, fragment interfaces and operation types are API. Private helpers, declaration order and formatting can change. Run both freshness checks with the locked tools. |
| Values | Generated responses snapshot decoded lists, nested lists and raw JSON containers. Use a copy for edits. Manually supplied constructor values, input collections and custom codec results remain caller-owned. Never mutate them while used as hash keys. Use ordinary sets and maps for models with value equality. |
| Inputs | Omitted input, explicit null, zero, false and empty lists are distinct. A codec that might return null accidentally should enable `rejectNullEncoding`. Preserve mode for enums changes the Dart types and requires fallback handling. |
| Numeric decoding | On VM, JS and Wasm a GraphQL Int accepts finite integral JSON numbers including `1`, `1.0` and `1e0` within the signed 32-bit range. Fractional numbers, strings and out-of-range values fail. |
| Results | GraphQL errors may accompany usable data. `dataOrThrow` is strict. Malformed results and decoder failures throw `GraphQLProtocolException`. Transport failures throw `GraphQLTransportException`. See [HTTP status handling](http.md) and [partial data](recipes.md#partial-data). |
| Lifetime | Cancel subscriptions before changing account. `close()` stops client-managed watches and subscriptions and suppresses their queued events. Already dispatched calls may complete. Check `isClosed` and the current session before applying a result. Callers close injected clients and transports. [Subscription recovery](subscriptions.md) does not guarantee replay. |
| CLI | [JSON v1](validation.md) keeps the first diagnostic. `--all-errors` explicitly selects v2. Additional fields can appear. Depend on documented codes and exit status, never exact human wording. A valid document may still have stale generated code. |

Core and builder follow [Dart package versioning](https://dart.dev/tools/pub/versioning)
independently. Within 1.x we support the preceding minor's generated client
on the newer runtime. A release changing public signatures, documented request
semantics or required manifest settings needs a major version. New optional
checks and additive report fields can ship in a minor release. Correctness
fixes that reject malformed input will be called out in release notes.
Regenerate when upgrading the generator. A file generated by a newer
version can require that newer runtime.

## Evidence and boundaries

- [Two generator workflows](validation-comparison.md) and [the 1.0 review](one-point-zero.md)
- [100 API schemas](public-apis.md) and [400 public SDL files](more-schemas.md)
- [Cache integrations](cache.md#observe-a-write-in-an-existing-screen) and [performance measurements](../benchmark/README.md#local-10-candidate-results)
- [First install and migration for Claude Code and Codex](agent-setup.md)

The onboarding checks exercise commands and examples in fresh projects.
They do not measure how long a new user takes to finish. The candidate
checks use local builds, with the published pair checked separately.
Incremental delivery, an offline write queue, automatic persisted query
negotiation, generated Flutter widgets and a built-in normalized store
remain outside 1.0.
