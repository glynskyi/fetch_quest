# Fetch Quest 1.0 stability review

> Historical review of 0.0.31. See [the 1.0 changes and compatibility policy](compatibility.md) for current behavior.

**Recommendation on 31 December 2026** — Keep 0.0.31 in preview. A legal
GraphQL name currently breaks Dart compilation, and a malformed response can
become a successful cache hit. Fix these before inviting teams to freeze
generated interfaces. Decide the remaining compatibility questions before
the first release candidate.

This review used [hosted core 0.0.31](https://pub.dev/packages/fetch_quest/versions/0.0.31)
and [builder 0.0.25](https://pub.dev/packages/fetch_quest_builder/versions/0.0.25)
on Flutter 3.50.4, Dart 3.14.4, macOS arm64. The examples below use synthetic
data. HTTP cases used an injected mock. [GraphQL.js 16.15.0](https://www.npmjs.com/package/graphql/v/16.15.0)
provided an independent check for the SDL and selection examples. These
targeted probes complement the [paired generation checks](validation-comparison.md).

## Fix before the first candidate

### 1. A valid operation can generate invalid Dart

In a disposable Flutter app with the versions above, create three files.

**`lib/schema.graphql`**

```graphql
type Query { book: Book! }
type Book { title: String }
```

**`lib/read.graphql`**

```graphql
query main { book { title } }
```

**`lib/api.fetch_quest.yaml`**

```yaml
schema: lib/schema.graphql
operations: [lib/read.graphql]
```

```sh
dart run fetch_quest validate --config lib/api.fetch_quest.yaml --json
dart run build_runner build
dart run build_runner build --only-check
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
dart analyze --fatal-infos lib
```

GraphQL.js accepted the operation. Fetch Quest reported `valid`. Both
freshness checks passed with build_runner 2.16.2+1 and 2.17.2. The CLI
and builder produced identical bytes. On both runs the analyzer exited 3
with `main_is_not_function` because the generated library declared a
top-level class named `main`.

A referenced enum or input object named `main` also failed analysis.
A field named `main` inside a result class worked.

**Exit test.** Reserve `main` for top-level Dart declarations in the
[emitter](../lib/src/compiler/emitter.dart). Exercise all three type sources,
both enum modes and a neighboring operation named `main2`. Preserve the exact
GraphQL operation name and document. Check a consumer that imports the
output and calls the generated constructor. Analyze the generated file
explicitly if a project's analysis options exclude generated directories.
Keep the field case as a control to avoid unnecessary API changes.

**Workaround today.** Rename the operation if its name and persisted request
are under your control. Otherwise keep this operation on the current client
until the generator can preserve the wire name.

### 2. An absent nullable field looks like a successful null

Change the operation to `query Read { book { title } }` and regenerate.
The same schema permits a null title. It still selects the field.

| Body returned with HTTP 200 | Observed on 0.0.31 | Expected policy |
| --- | --- | --- |
| `{"data":{"book":{"title":null}}}` | Decodes to null | Accept |
| `{"data":{"book":{}}}` | Also decodes to null | Reject an absent unconditional field, or require an explicit compatibility option to allow it |
| `{"data":{"book":{}}}` with `title @include(if: $show)` and `$show` false | Decodes to null | Accept the skipped selection |

GraphQL.js returned an explicit null for the first query over an empty book
object and omitted the field when skipped. See [field collection and execution](https://spec.graphql.org/September2025/#sec-Executing-Selection-Sets).

To reproduce the cache consequence, inject a mock returning the second body
above and use this in-memory store. Import `package:fetch_quest/cache.dart`
and the generated library.

```dart
Map<String, Object?>? stored;
final cache = GraphQLCacheAdapter(
  read: (_) => stored,
  write: (_, {required data}) => stored = data,
);
for (var i = 0; i < 2; i++) {
  final result = await client.executeCached(const Read(), cache: cache);
  print(result.dataOrThrow.book.title);
}
```

The two calls printed null twice with one POST, one write and zero cache
failures. The first call accepted an incomplete network response before
the store had participated in any hit. Real adapters must already return
null for incomplete reads. This mock deliberately returns the prior write
to isolate what the decoder accepts.

**Exit test.** Preserve unconditional presence independently of nullability
during [projection](../lib/src/compiler/compiler.dart). Check response keys
including aliases before decoding nullable fields. Verify merged fragments,
conditional and unconditional duplicates, lists, union variants and partial
GraphQL errors. A malformed response must retain the raw envelope for
diagnosis and skip the cache write. An incomplete cache hit should trigger
one network read. Preserve explicit nulls and legitimate omissions. Review
[existing lenient scalar cases](../test/scalar_test.dart) and document the
behavior change before shipping it.

## Decide before freezing compatibility

### SDL validation has a narrower scope than operation validation

Use the `Read` operation above. Add the declaration before the schema and
append the indicated use after `title: String`. These are independent cases.

| Declaration | Field annotation | GraphQL.js schema build | Fetch Quest validation and generation |
| --- | --- | --- | --- |
| None | `@typo` | Unknown directive | Passed |
| `directive @flag(test: Int!) on FIELD_DEFINITION` | `@flag` | Required argument missing | Passed |
| `directive @flag on FIELD_DEFINITION` | `@flag @flag` | Repeated directive | Passed |
| `directive @flag on OBJECT` | `@flag` | Wrong location | Passed |

Both tools accepted the single use of `@flag` when declared on
`FIELD_DEFINITION` without arguments. Putting `@typo` on the executable
selection failed in Fetch Quest.
The [SDL implementation](../lib/src/compiler/schema.dart) checks built-ins
and indexes custom definitions. The [operation compiler](../lib/src/compiler/compiler.dart)
uses those definitions to check executable directives.

**Decision.** Add a second pass for SDL directive applications after collecting
definitions. Include extensions, argument coercion and repeatable directives.
Pair each failure with a valid neighbor from the [directive rules](https://spec.graphql.org/September2025/#sec-Directives-Are-Defined).
Distinguish incomplete federated SDL from complete local definitions.
If deferred, publish the exact boundary in the support table and avoid
claiming complete schema validation. Introspection cannot reconstruct
arbitrary applied directives.

### Adding an operation can rename an existing result

Generate `Read` alone. Its result is `ReadData` and the book is
`ReadDataBook`. Append `query ReadData { book { title } }` in the same
library and regenerate. The first query now returns `ReadData2`, with a
`ReadData2Book` child. The original source documents still validate.

**Decision.** Define the unit of compatibility as a generated library with
a fixed input set. Document collision rules, test stability under file
reordering and publish a before/after declaration diff on upgrades. For
large migrations, use separate manifests and keep generated names behind
repository interfaces. Record changed operation documents separately from
Dart renames so teams can review persisted request registrations.

### Numeric decoding differs across Dart targets

Generate `query Count { count }` from `type Query { count: Int! }`.
Pass each JSON object through `jsonDecode` and `const Count().decode`.
Run the fixture with the Dart VM and again after `dart compile js -O2`
using Node.

| JSON value of count | VM | Compiled JavaScript |
| --- | --- | --- |
| `1` | 1 | 1 |
| `1.0`, `1e0` | FormatException | 1 |
| `1.5`, `2147483648` | FormatException | FormatException |

**Decision.** The current [generated check](../lib/src/compiler/emitter.dart)
uses a Dart `int` pattern. Prefer equivalent handling of finite, integral
numbers within the [GraphQL Int range](https://spec.graphql.org/September2025/#sec-Int)
on both targets. Preserve strict input bounds. Add wire fixtures on the VM,
JavaScript and Wasm alongside the [existing numeric tests](../test/numeric_test.dart).
If strict token spelling matters, a decoded number alone is insufficient.

### Runtime contracts worth making explicit

These observed behaviors are useful migration tests. Several are already
documented and need regression coverage across package upgrades.

| Probe | Observed behavior | Acceptance check |
| --- | --- | --- |
| Send a synchronous subscription event, pause before delivery, close the client, then resume | A buffered event still arrived. Awaiting listener cancellation before closing dropped it. An in-flight query on an injected HTTP client could still complete in either case. | Follow [the sign-out sequence](subscriptions.md#end-a-shared-session). Also gate late query results on the current session. Verify no old result reaches the new screen or store. |
| Return HTTP 503 with `application/graphql-response+json`, data and no GraphQL errors | `dataOrThrow` returned the data. The result retained status 503. | Keep status and GraphQL outcome separate in mutation examples. A read or retry needs its own eligibility check. See [HTTP status handling](http.md#read-the-http-status). |
| Decode a `[String!]!` field twice with equal lists, then assign to index zero on one result | The write succeeded and equality changed. A fixed-length list permits replacing elements. | Choose whether to guarantee immutable decoded lists or document that callers must avoid mutations after comparison or hashing. Measure the cost before wrapping nested lists. |
| Add `scalar ISBN` and `Book.id: ISBN!` to the book schema. Enable automatic keys and [all three cache checks](validation.md#enforce-cache-policy-in-ci). | No override returned `cacheAdvice`. Both `--cache-key Book=id` and `--cache-key Book=` passed. The latter reported `disabled` and zero missing paths. | Count disabled paths separately. Compare the disabled set against a reviewed allowlist. Check both reader and writer policies in the target store. |

## Release evidence to require

The [CI workflow](../.github/workflows/ci.yml) already exercises minimum and
stable Flutter, Chrome, a Windows CLI subset, incremental builds, coexistence with
graphql_codegen, two cache integrations and offline examples. Preserve these
checks. Add the following evidence to each candidate.

1. **Upgrade an existing consumer.** Compile the prior generated files with
   the candidate runtime, then regenerate using both paths and analyze the
   actual consumer. Record supported combinations of core, builder,
   build_runner and SDK. Test the lowest allowed core alongside the newest
   allowed core when the builder constraint spans multiple minor releases.
2. **Check the CLI contract.** Snapshot report version, status, exit,
   coordinates and redaction on valid input, invalid input and simultaneous
   policy failures. Keep first-error behavior available when introducing
   multiple diagnostics. Include a Windows fixture using the same manifest.
3. **Test what ships.** Existing [incremental checks](../tool/check_builder.dart)
   use a local override. Also stage the committed builder subtree and run
   the consumer with hosted dependencies and no override before publishing
   the adapter. Verify the archive, lockfile, generated source and offline
   execution. Keep the current Flutter requirement visible until a
   standalone Dart resolution test is supported.
4. **Preserve behavior under change.** Run the cache and sign-out cases
   above through real store adapters and local transports. Include a rollback
   to the previous reader after a mutation. Compare generated request bodies,
   old and new Dart types, number of writes and visible state.

A native cache engine, more transports, persisted query automation and a
full federation toolchain can follow 1.0. The release decision should rest
on correctness and compatibility for the workflows the package advertises.
