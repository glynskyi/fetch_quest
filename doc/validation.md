# Validation errors in CI

Use `validate --json` to decide how to handle a failure without parsing
a compiler message. By default the command stops at the first error and leaves generated
Dart files untouched.

```sh
dart run fetch_quest validate --json --schema schema.graphql books.graphql
```

For example, save this schema as `schema.graphql` and
`query Read { title }` as `books.graphql`.

```graphql
enum Format { HTML TEXT }
type Query {
  title(style: Format = "HTML"): String
}
```

GraphQL expects the enum member `HTML` without quotes. The command exits
with code 1 and writes one JSON object to stdout. Shown here with indentation.

```json
{
  "version": 1,
  "status": "invalid",
  "summary": null,
  "metadataWarnings": [],
  "scalarAudit": null,
  "error": {
    "code": "invalidEnumDefault",
    "file": "schema.graphql",
    "line": 3,
    "column": 9,
    "owner": "Query.title(style:)"
  }
}
```

Run the command without `--json` locally for the diagnostic and suggested
correction. With a manifest, use `dart run fetch_quest validate --json
--config lib/books.fetch_quest.yaml` before the build.

## Read the report

Check `version` and `status` first. Version 1 reports with status `invalid`
or `inputError` include an `error` object starting in Fetch Quest 0.0.20.
For either status the process exits with code 1. Treat unknown codes and
missing details as a failed check. Ignore extra fields.

| `error.code` | What to check |
| --- | --- |
| `graphqlSyntax` | GraphQL syntax in the schema or a document |
| `graphqlValidation` | Schema definitions and the rules for operations and fragments |
| `invalidDefault` | A default value and its declared input type |
| `invalidEnumDefault` | An enum default, including defaults inside input objects and lists |
| `invalidIntrospection` | The JSON snapshot and the metadata needed to convert it to SDL |
| `invalidConfig` | The manifest, cache key settings, file paths and operation patterns |
| `invalidScalarMapping` | The scalar mapping file and codec configuration |
| `undeclaredScalar` | A mapping names a type that the schema does not declare as a custom scalar |
| `invalidInput` | Other invalid input. Rerun locally for details. |
| `inputError` | The filesystem path and read permissions |

Only `code` is required. Use the other fields when present.

- `file` identifies an input. An absolute path can be shortened to its
  filename. Treat this string as a display label.
- `line` and `column` start at 1. The location can point to the
  argument, variable or field name, as it does for `style` above.
  When `convertedSdl` is true, the
  coordinates refer to the GraphQL text returned by
  [`importIntrospection`](../README.md#import-a-schema). The JSON snapshot
  itself has different line numbers.
- `owner` identifies a default by its GraphQL name and path.
  In `Read.$options[0].styles[1]`, the failure concerns the second style of
  the first options object. List indices start at zero.
- `scalar` identifies a scalar mapping. For an invalid setting, the
  location points to the YAML setting key when available. For a missing
  custom scalar declaration, it points to the scalar key.

The error object omits source excerpts, literal values and raw exception
messages. Reports can still identify files, operations and schema fields.
Keep them with your project's build logs.

A successful validation exits with code 0 and status `valid`. The optional
scalar audit can instead produce `scalarRisk` and exit 1 when
`--fail-on-scalar-risk` is enabled. That report has a completed summary and
[audit results](scalars.md#json-validation-report). Help and command usage
errors use text output. Usage errors exit with code 64.

## Audit cache selections

Run a [cache audit](cache.md) to review the selections a normalized store
will receive. Use this command with the repository's example files.

```sh
dart run fetch_quest validate --json --audit-cache --schema example/schema.graphql example/cache.graphql
```

The example reports six missing selections. Add `--add-cache-keys` to
audit the generated requests with automatic keys. With `--config`, set
`add_cache_keys: true` in the manifest instead. Both approaches leave the
operation source and generated Dart response fields unchanged.

The detailed `cacheAudit` object contains `riskCount` and `findings`. Each
finding includes the operation name, a dot-separated response path using
aliases, the parent type, the required field and one-based line and column.
The file label follows the same rules as validation errors. The location
points to the operation, containing field or conflicting selection.
If `conflict` is true, rename the alias or remove the incompatible selection
before enabling automatic keys. Generation refuses conflicting additions.

`--audit-cache` is advisory. `--fail-on-cache-risk` runs the audit and exits
with code 1 and status `cacheRisk` for missing required selections. The
[advice and deprecation checks](#enforce-cache-policy-in-ci) are independent.
Run the scalar-only commands when piping results into the scalar
helper examples. An invalid document returns a null `cacheAudit` when requested.
Without a cache audit flag, the report omits the key.

For Dart integrations, pass `onCacheRisk` to `validate`, `validateSources`
or `FetchQuestProject.validate`. Both `generate` and `generateSources` accept
`addCacheKeys` and `cacheKeys`, just like the validation functions.

### Review custom scalar IDs

A field named `id` can return a custom scalar such as `Barcode`. The generator
cannot tell whether your store treats that value as a stable entity key.
The cache audit reports a separate suggestion for each nested response path
where this field could be selected without arguments and is missing, aliased,
conditional or in conflict. It checks concrete types, including members of
unions and interfaces. An unconditional, unaliased `id` needs no suggestion.

If the store uses that ID, set `cache_keys: {Copy: [id]}` in the manifest or
pass `--cache-key Copy=id` with `--schema`. Audit both reads and writes.
Missing configured fields then count as risks until selected explicitly or
added with `add_cache_keys: true`. To document that a type has no key, use
`cache_keys: {Copy: []}` or `--cache-key Copy=`. Any explicit policy for a
type suppresses the custom ID suggestion for that type.

Revalidate after choosing keys. For a union or interface, two members can
return different scalar types for `id`. A suggestion checks the named type.
Adding the field can still conflict with another member's response shape.
In that case, choose compatible keys or explicitly opt out for that type.

In detailed JSON, `cacheAudit` includes `adviceCount` and `advice` when there
are suggestions. Each item has the finding fields plus `scalar`, `deprecated`
and `schema`. The top-level position identifies the operation selection.
The nested position points to the field name in the schema. In Dart,
pass `onCacheKeyAdvice` to the same validation functions as `onCacheRisk`.
Suggestions alone never trigger `--fail-on-cache-risk`. A project with zero
risks can still need a store policy. See the [mixed-client example](cache.md#roll-out-a-custom-scalar-id).

### Group cache findings

```sh
dart run fetch_quest validate --group-cache --json --schema example/schema.graphql example/cache.graphql
```

This reports the same six missing selections in four groups. For example,
the two missing `Book.id` selections share one group. `--group-cache` implies
an audit. It works with `--config`, `--fail-on-cache-risk` and scalar audits.

Grouped JSON always includes `riskCount`, `groups`, `adviceCount` and
`adviceGroups` inside `cacheAudit`. Each group contains `type`, `field`,
`count`, `conflictCount` and up to three detailed `examples` with source
positions. Advice groups also include `scalar`, `deprecated` and `schema`. When the first conflict
occurs after the third example, its location replaces the last sample.
Omit `--group-cache` and use `--audit-cache` to see every path.

### Find operations by cache key

```sh
dart run fetch_quest validate --cache-operations --group-cache --json --add-cache-keys --schema example/cache_union/schema.graphql example/cache_union/shelf.graphql
```

This [union example](cache.md#review-both-sides-of-a-union-update) lists
`ReadShelf` and `ClearPins` for both `Book.id` and `Preview.id`.
The deprecated `Book.id` returns a custom scalar. The query and mutation
need a replacement policy even though automatic selection leaves zero
required fields missing.

`--cache-operations` enables the cache audit and adds `cacheAudit.keys`.
Each entry identifies a `type`, `field`, `scalar` and `policy`. Its
`operations` list names every affected `operation`, its `kind` (query,
mutation or subscription) and three counts.

| Field | What it counts |
| --- | --- |
| `count` | Distinct response paths. Two aliases count twice, merged selections at the same path count once. |
| `missingCount` | Paths where the request does not guarantee this required key or custom ID candidate, after automatic selections. |
| `conflictCount` | Missing paths where a different selection occupies the key's response name. This is a subset of `missingCount`. |

For instance, `query Read { a: book { id } b: book { title } }` reaches
`Book.id` twice but omits it once. Renaming `title` to `id: title` leaves
one path missing and adds one conflict. Resolve the alias before enabling
automatic keys. The three-example limit on grouped findings doesn't limit
the operations list.

| Policy | Meaning |
| --- | --- |
| `default` | Selectable `id` of type `ID`, `Int` or `String` |
| `configured` | Field listed in an explicit key policy |
| `candidate` | Custom scalar `id` without an explicit policy, even if already selected |
| `disabled` | Eligible `id` with an explicit empty key list |
| `shared` | Deprecated ID selected directly through an interface, including one inserted automatically |

The list describes the schema fields available on nested objects. An entry
doesn't guarantee that the server returned a value or the store used it.
The list excludes root fields and `__typename`. Disabled and shared rows
have zero missing paths and conflicts. A missing interface ID can produce
a single finding that affects several concrete types. Each affected type
counts that path independently. Use `riskCount` and `adviceCount` for
project totals.

Each key includes a `deprecated` boolean and a `schema` object containing a
safe file label when available, plus one-based `line` and `column`. For an
introspection snapshot, `schema.convertedSdl: true` means the coordinates
refer to the converted SDL. The audit omits the deprecation reason.
When an active default, configured or shared key is deprecated, even a
regular `--audit-cache` includes its definition in `cacheAudit.deprecatedKeys`.
An unconfigured candidate or an opt-out alone does not count as an active key.

In Dart, pass `onCacheKeyUsage` to `validate`, `validateSources` or
`FetchQuestProject.validate` for a `CacheKeyUsage` record per path and key.
Use `onCacheKeyCoverage` to receive a `CacheKeyCoverage` record with
`usage`, `missing` and `conflict` for the same path. Either callback works
on its own. Both run before risk and advice callbacks. Invalid documents
produce no partial coverage.

### Enforce cache policy in CI

```sh
dart run fetch_quest validate --config lib/api.fetch_quest.yaml --group-cache --fail-on-cache-risk --fail-on-cache-advice --fail-on-deprecated-cache-key --json
```

Choose the checks that fit your store. Each enables a cache audit.

| Flag | Exit 1 when | Status |
| --- | --- | --- |
| `--fail-on-cache-risk` | Required selections are missing or conflict | `cacheRisk` |
| `--fail-on-cache-advice` | A custom ID suggestion still needs review | `cacheAdvice` |
| `--fail-on-deprecated-cache-key` | `cacheAudit.deprecatedKeys` contains an active default, configured or shared key | `deprecatedCacheKey` |

Deprecation alone leaves the risk and advice checks successful. A deprecated
custom ID candidate or disabled key by itself does not fail the deprecation
check. Opting out of a concrete type does not remove a deprecated interface
ID explicitly selected in the document. That selection still appears as
`shared` and fails the deprecation check.

When several checks fail, the status order is `scalarRisk`, `cacheRisk`,
`cacheAdvice`, then `deprecatedCacheKey`. The JSON report includes every
requested audit. Validation never modifies generated output.

### Replace a deprecated interface key

In the [catalog schema](../example/cache_interface/schema.graphql),
`Product.id` and `Book.id` are deprecated. `Album.id` is still current.
Run this check on the [query and mutation](../example/cache_interface/catalog.graphql).

```sh
dart run fetch_quest validate --schema example/cache_interface/schema.graphql --add-cache-keys --cache-operations --fail-on-deprecated-cache-key example/cache_interface/catalog.graphql
```

Automatic selection adds the shared ID. The command exits 1 even though
all required fields are present. After confirming that your store uses
`uid` as a stable key for each concrete type, check the replacement.

```sh
dart run fetch_quest validate --schema example/cache_interface/schema.graphql --cache-key Book=uid --cache-key Album=uid --cache-operations --add-cache-keys --fail-on-deprecated-cache-key --fail-on-cache-risk example/cache_interface/catalog.graphql
```

This exits 0. To see which selections the generator supplied, omit
`--add-cache-keys` and `--fail-on-cache-risk`. For each concrete type,
`Browse` requests `uid` on one of two paths and `Rename` omits it on its
only path. Apply the same policy to the store, readers and writers when
you deploy the change.

## Find an obsolete scalar mapping

Suppose your schema no longer declares `scalar Timestamp` and
`lib/scalars.yaml` still contains this entry.

```yaml
scalars:
  Timestamp:
    type: DateTime
    import: time.dart
    fromJsonFunctionName: readTime
    toJsonFunctionName: writeTime
```

Run `validate --json` with that mapping, either via `--scalars` or the
manifest. For an otherwise valid schema and operation, the report contains
the following `error` object.

```json
{
  "code": "undeclaredScalar",
  "file": "lib/scalars.yaml",
  "line": 2,
  "column": 3,
  "scalar": "Timestamp"
}
```

Check that the manifest selects the intended schema. If the scalar was
renamed, update the mapping key. If it was removed, delete the obsolete
entry. Built-in scalars and object types cannot use custom scalar mappings.
After validation passes, run the [nullable input audit](scalars.md#audit-nullable-inputs)
and verify the generated library with `generate --check`.

## Collect independent errors

Use `dart run fetch_quest validate --config lib/api.fetch_quest.yaml --all-errors --json`
for **JSON v2**. Read `errors` instead of `error`. Each affected operation
has its first validation failure and an `operation` name. A shared broken
fragment can appear once for each reader. Results follow the compiler's input
order. A schema, syntax, file or other document-wide failure can stop the run
with a single diagnostic and no operation. An invalid document returns no
partial summary, hashes or audits. On a successful compile `errors` is empty,
even if a separate policy check fails. Always check `status` and the exit code.

JSON diagnostics omit source text and variable values. They can identify your
operations, types, fields and source paths. Keep reports in your project.
Human diagnostics go to stderr. Invalid inputs and failed checks return 1.
Invalid CLI options return 64. Use `generate --check` separately for freshness.

## Compare readers and writers

Run `check-cache` from the package root with the manifests that share
one store. A single manifest can contain both readers and writers.
The [shelf manifest](../example/cache_union/shelf.fetch_quest.yaml) exercises
a union with one keyed and one embedded member.

```sh
dart run fetch_quest check-cache example/cache_union/shelf.fetch_quest.yaml
dart run fetch_quest validate --config example/cache_union/shelf.fetch_quest.yaml --operation-hashes --cache-origins --fail-on-disabled-cache-key --allow-disabled-cache-key Preview --json > after.json
```

Expect one compared type, `Book`, and zero inconsistencies. Both operations
select `isbn` automatically. `Preview` is embedded on both sides. If you also
disable `Book`, the second command still fails because the exception is
specific to `Preview`. Compare `after.json` to the last reviewed report
[by operation](#compare-request-documents) before updating persisted requests.

For separate libraries, pass all manifests in one call.

```sh
dart run fetch_quest check-cache --json lib/read.fetch_quest.yaml lib/write.fetch_quest.yaml
```

Queries are readers. Mutations and subscriptions are potential writers.
For each shared concrete object with a declared or candidate key on either
side, the command compares field names and scalar types and checks every
path for missing keys and `__typename`. Explicit and injected selections
count equally. Composite field order is ignored. A key on just one side,
a conditional identifier or an alias occupying the key can fail the check.
Unconfigured custom `id` scalars count as candidates. Confirm the store can
use them. Pass unrelated services in separate invocations.

A count can stay the same even when a different type takes the place of
`Book`. Require the concrete types that must keep sharing keys in CI.

```sh
dart run fetch_quest check-cache --expect-type Book --json example/cache_union/shelf.fetch_quest.yaml
```

Repeat `--expect-type` for each required type. Other shared types are still
checked. Expecting `Preview` in this example fails because both sides disable
its key. A missing reader, missing writer or misspelled type also fails.

When a type is missing, `missingReasons` maps its name to one reason.
`notSelected` means no concrete selection matched the name. Check spelling
and selected fields. `disabled` means every selection disabled its key.
Otherwise `readerOnly` and `writerOnly` identify a missing direction, and
`unkeyed` means neither side supplies a key.

The JSON report keeps `comparedTypes` as a count. `comparedTypeNames` lists
the sorted names, `missingExpectedTypes` lists absent expectations and
`issues` describes key mismatches, including one-based manifest numbers,
operation names, aliases and missing selections. A compared type can still
have an issue. Exit 0 means every expectation and comparison passed, 1
signals a mismatch or missing expectation and 2 means invalid input.
The check reads local files only. It cannot verify
a store's key function, actual ID values, stale data or write behavior.
[Test both stores](cache.md#check-what-each-union-reader-needs) with your own fixtures.

## Compare operation inputs

Run this from a package containing both old and new manifests. Give each
manifest the schema and documents from its own revision. Both must validate.

```sh
dart run fetch_quest compare-operations before/api.fetch_quest.yaml after/api.fetch_quest.yaml
```

Suppose `Rename` used to pass a literal title and now takes `$title: String!`.
The report identifies the caller that needs a value without printing the literal.

```text
Rename  inputs changed
  $title  absent -> String! (required)
Changed operations: 1. Review existing callers: 1.
```

Add `--json` to get `changes` sorted by operation name. Each entry has
`beforeKind`, `afterKind`, `requiresReview`, `documentChanged`, `inputs`
and `changedInputTypes`. A null kind means the operation was absent.
A selection edit, including a change in a shared fragment, can change the
document without changing any input. A new required `Filter.category` can
change the inputs even if the document has identical bytes.

- Exit 1 flags an existing operation that was removed, changed kind or
  changed its input contract. Even an optional addition requests review.
  Compare `before` and `after` at each input path. Null means absent.
  A non-null input with a default can still be omitted. Reachable nested
  fields, list nullability, OneOf status and enum membership are checked.
- Exit 0 allows new operations and document-only changes. Review those
  separately for response compatibility and persisted request hashes.
  Operation renames appear as removal and addition.
- Exit 2 indicates an invalid manifest or GraphQL project. Run `validate`
  on the reported manifest number to see local diagnostics.

By default the comparison tracks whether a default exists. Add
`--compare-defaults` to flag a change such as `Filter.limit: Int = 10`
becoming `Filter.limit: Int = 20`. The command exits 1 and includes
`"changedDefaults": ["Filter.limit"]` on the affected operation. The
report omits the literals. Adding or removing a default still appears in
`inputs`. Object field order is ignored. List order matters.

The same flag checks arguments omitted from a selected field in both
revisions. For `titles: books`, changing `books(first: Int! = 10)` to use 20
reports `titles(first:)`. Adding or removing an argument default also
counts. An explicit literal, `null` or a variable binding in either revision
excludes that argument. This is a static check. It cannot tell whether an
app will omit a bound variable at runtime. On an interface, defaults are
checked on the concrete fields that resolve the request.

## Compare selected outputs

A query can keep the same persisted hash while its result becomes unsafe
to decode. Compare both contracts before regenerating.

```sh
dart run fetch_quest compare-operations before/api.fetch_quest.yaml after/api.fetch_quest.yaml --compare-outputs --compare-defaults
```

Suppose `query Shelf { catalog { titles: books { title } } }` stays the same
and the server changes the default page size and allows nulls in the list.

```text
Shelf  inputs and outputs changed
  catalog.titles(first:) changed default value
  catalog.titles  [Book!]! -> [Book] [breaking nullabilityChanged]
Changed operations: 1. Review existing callers: 1.
```

Only previously selected response keys are compared. Aliases and fields
reached through fragments keep their response paths. A path such as
`hits<Book>.title` applies only to the `Book` branch. The comparison follows
queries, mutations and subscriptions and checks every list level.

| Change to a selected output | Result |
| --- | --- |
| A key disappears, becomes conditional, permits nulls, changes named type or gains or loses a list layer | Breaking |
| An enum value or concrete member disappears | Breaking |
| An enum gains a value | Breaking for a previous `reject` decoder, warning for `preserve` |
| A field becomes unconditional, nulls are disallowed or an interface or union gains a member | Warning |

A breaking change or input review exits 1. Warnings alone exit 0. Check
exhaustive switches when regenerating, including on warnings. A new
selection can change the document without breaking the previous reader.
Use `--json` for an optional `outputs` array on each affected operation.
Entries have `path`, `code`, `severity`, `before` and `after`, plus sorted
`addedMembers` or `removedMembers` when applicable. Missing fields have
`after: null`. Use `--github-actions` instead of `--json` to emit annotations
in a workflow step. Both modes omit source text and default literals.

A missing schema field can make the new project invalid. The command still
exits 2. When possible, `removedFields` in the error report identifies
declarations that disappeared from the previous selection. Fix the project
and rerun to get the complete comparison.

In Dart, call `after.changesFrom(before, compareDefaults: true, compareOutputs: true)`
on two `ProjectInspection` instances. Both options default to false.
The check does not run application codecs or compare Dart scalar mappings.
Regenerate and analyze callers after review.

## Check a mock response

Start with the included [response](../example/cache_union/shelf.json).
From a checkout, run the following command.

```sh
dart run fetch_quest check-fixture --config example/cache_union/shelf.fetch_quest.yaml --operation ReadShelf --input example/cache_union/shelf.json --json
```

The fixture passes. In a copy, remove `title` and `pinned` from the book.
One run now reports `shelf[0].title` and `shelf[0].pinned` as `missingField`.
The preview only needs its own selected fields. The command accepts a JSON
object containing `data`. Pass `--data-only` for the inner map. For a stream,
check the GraphQL response inside each event's payload.

Paths follow response aliases and zero-based indices. A nullable selection
still needs its key, but it can hold an explicit null. Absent conditional
fields are skipped. The check follows the generated discriminator for
abstract types and checks the common fields for an unknown variant. It
stops at a missing parent or malformed container and continues with siblings.
Add `--check-wire-formats` to check non-null values mapped with
`wireFormat: HH:mm`. For example, `24:01` at `slots[1].start` reports
`invalidTimeHour` at that path. The other time codes are `invalidTimeMinute`
and `invalidTimeFormat`. Reports omit raw values. In Dart use
`inspection.checkFixture(operation, data, checkWireFormats: true)`.
The default check only examines shape. Test application codecs, cache-only
fields and the response's `errors` separately.

Exit 0 means no issues. Exit 1 returns all `issues` with a `path` and
`code` (`missingField`, `unexpectedNull`, `expectedList`, `expectedObject`
or `invalidTypeName`). Exit 2 means invalid input, including a missing
operation, an unreadable fixture or a response without a data object.
Both commands return 64 for incorrect CLI usage.

For multiple fixtures, load a `FetchQuestProject` from
`package:fetch_quest/config.dart` and reuse the inspection in Dart tests.

```dart
final current = project.inspect();
final issues = current.checkFixture('ReadShelf', data);
final changes = current.changesFrom(previousProject.inspect());
```

The runtime decoder still fails at the first malformed field. The inspection
runs offline without invoking codecs or sending a request.

## Compare request documents

Run both versions against the same operations. For example, from a checkout
compare the default selections with an automatic key policy.

```sh
dart run fetch_quest validate --schema example/cache_union/schema.graphql --json --operation-hashes --cache-origins example/cache_union/shelf.graphql > before.json
dart run fetch_quest validate --schema example/cache_union/schema.graphql --json --operation-hashes --cache-origins --cache-key Book=isbn --add-cache-keys example/cache_union/shelf.graphql > after.json
dart run example/compare_operations.dart before.json after.json
```

The [comparison](../example/compare_operations.dart) lists added and removed
operations, changed documents and changed cache coverage by operation.
Exit 0 means the compared data agrees, 1 means something changed and 2 means
the reports could not be compared. Review readers and mutations together.
A schema-only change such as a new nullable type may keep both reports
identical. Also regenerate, diff Dart types and analyze callers.

`operationHashes` maps each operation name to the lowercase SHA-256 of
the UTF-8 bytes of its generated `document`, including reachable fragments
and injected selections. It excludes variables and HTTP headers. It does
not register a persisted query or implement server negotiation. Hashes can
reveal that two documents are identical. Avoid embedding secrets in queries.

`--cache-origins` includes the operation coverage rows plus `selectedCount`,
`insertedCount` and `disabledCount`. Each path is classified once. A missing
path takes priority over an insertion and `conflictCount` is a subset of
`missingCount`. Disabled ID paths are counted even when the source selects
the field. These counts describe the active key policy. They cannot prove
that a particular store will satisfy another reader.

Add `--fail-on-disabled-cache-key` to reject unreviewed opt-outs, then add
`--allow-disabled-cache-key Preview` for each reviewed object. This option
takes a type name and requires the strict check. It leaves the opt-out visible.
See `cacheAudit.disabledCount` and `cacheAudit.unreviewedTypes`. If multiple
checks fail, the order is `scalarRisk`, `cacheRisk`, `cacheAdvice`,
`deprecatedCacheKey`, `disabledCacheKey`. Inspect the other counts too.
