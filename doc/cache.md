# Use a normalized GraphQL cache

Fetch Quest can read and update the same entities as an existing
[graphql](https://pub.dev/packages/graphql) or
[Ferry](https://pub.dev/packages/ferry_cache) client. Your app owns the store.
Calls to `execute`, `watchQuery`, `subscribe` and mutation reconciliation keep
their existing behavior. Import `package:fetch_quest/cache.dart` and call
`executeCached` to opt in per operation.

## Share a book between two screens

An existing screen reads `book(id: "42")` with `__typename`, `id`, `title`
and `status`. Its query also asks for the root `__typename`. A new screen uses
the operations in [cache.graphql](../example/cache.graphql).

```graphql
query CachedBook($id: ID!) {
  book(id: $id) { label: title status }
}

mutation PublishBook($id: ID!) {
  editBook(id: $id, patch: {status: PUBLISHED}) { status }
}
```

By default, the mutation asks for just `status`. It can succeed while the
existing screen still shows a draft. The store needs the book's type and ID
in the **response** to associate the change with the query result. Passing
`$id` as an argument doesn't provide those fields.

Run the [offline example](../example/cache.dart) from the repository root.

```sh
dart run fetch_quest validate --audit-cache --schema example/schema.graphql example/cache.graphql
dart run fetch_quest generate --add-cache-keys --schema example/schema.graphql --output example/cache.g.dart example/cache.graphql
dart run example/cache.dart
```

The audit reports six missing selections. Generation adds `__typename` at
both roots and `__typename` and `id` on both books. The generated mutation model
still exposes just `status`. Select `id` explicitly if your Dart code needs it.
The first request reads the draft, and the second publishes it. Both screens
can now read `Dune` and `PUBLISHED` from the store without another request,
even though the mutation omitted the title.

## Match the store's key policy

Choose explicit selections in the GraphQL source or opt in to
`--add-cache-keys`. This generation option changes the document sent by
every call using those operations, including uncached calls. Update any
persisted operation hashes. It leaves the source files and typed models
unchanged. Use the same options for `generate --check` and `validate`.

- Query and mutation roots receive `__typename` only. Subscription roots
  retain their single field.
- Nested objects receive `__typename`. The default entity key is an
  `id` of type `ID`, `String` or `Int` with no required arguments. A type name alone
  cannot identify an individual book.
- Use unconditional, unaliased selections for keys. For example, `bookId: id`
  leaves room for the generator to add `id`. An alias like `id: title` takes
  that response name, so generation with automatic keys fails. Rename the alias.
- For a schema where a book is identified by ISBN and edition, use
  `--cache-key Book=isbn,edition`. Repeat the flag for other object types.
  Configure concrete object types, including members of interfaces and
  unions. Supply a matching policy in the store. Each key field must return a
  single scalar and be selectable without arguments.

For the [CLI or builder manifest](build_runner.md), use the same schema and
operations as your app. This example assumes a schema with both key fields.

```yaml
schema: lib/schema.graphql
operations: [lib/books.graphql]
add_cache_keys: true
cache_keys:
  Book: [isbn, edition]
```

Omit `cache_keys` for the defaults. An empty field list such as `Book: []`
disables the entity key for that type. Setting a key policy alone lets you
audit the source without adding fields. When generation is enabled the audit
checks the resulting document. Use `--fail-on-cache-risk` in CI to fail on
remaining risks.

```sh
dart run fetch_quest validate --add-cache-keys --fail-on-cache-risk --schema example/schema.graphql example/cache.graphql
```

The audit checks selections. It cannot verify that IDs are unique, a nullable
key has a value, or both clients use the same store policy.

## Roll out a custom scalar ID

A library identifies each copy by a barcode. The schema declares
`Copy.id: Barcode!`, where `Barcode` is a custom scalar. The query and mutation
share a fragment.

```graphql
fragment Availability on Copy { available }
query GetCopy { copy { title ...Availability } }
mutation BorrowCopy { borrowCopy { ...Availability } }
```

Run these checks from the repository root. The first command groups findings
by type and field, with counts and example paths. Use `--audit-cache` instead
to see each path separately.

```sh
dart run fetch_quest validate --group-cache --add-cache-keys --schema tool/cache_interop/schema.graphql tool/cache_interop/books.graphql
dart run fetch_quest validate --fail-on-cache-risk --add-cache-keys --cache-key Copy=id --schema tool/cache_interop/schema.graphql tool/cache_interop/books.graphql
dart run tool/check_cache.dart
```

The first audit reports **zero risks** and flags `Copy.id` for review at
`GetCopy.copy` and `BorrowCopy.borrowCopy`. Automatic keys add `__typename`
but skip custom scalar IDs by default. This advice alone never fails
`--fail-on-cache-risk`. The second command confirms that the following policy
adds the ID in both places. Use it when the store identifies a copy by its
type and barcode.

```yaml
add_cache_keys: true
cache_keys:
  Copy: [id]
```

The last command runs the pair against both stores with a mock server.
`GetCopy` starts with `available: true`. Borrowing succeeds and returns
`available: false` in every case. The next cache-first read and the existing
screen's direct store read agree.

| Query selects `id` | Mutation selects `id` | Both screens after borrowing |
| --- | --- | --- |
| No | No | Still available |
| Yes | No | Still available |
| No | Yes | Still available |
| Yes | Yes | Borrowed, with the original title |

Regenerate both operations together. While reviewing the key policy, you can
use `CachePolicy.noCache` to bypass the store. This leaves existing entries
untouched. If either operation still omits the ID, refresh the query after
the mutation to repair the cached result.

```dart
await client.executeCached(
  const GetCopy(),
  cache: cache,
  policy: CachePolicy.networkOnly,
);
```

One refresh updates both screens on their next read. Repeat it after each
edit until both responses supply the key. To switch back to the old writer,
keep `__typename` and `id` in its selection. The test verifies that returning
the copy through that writer updates both readers without another fetch.

## Check what each union reader needs

`dart run tool/check_cache.dart` also exercises a list of library holdings in
both stores. `ListHoldings` selects only `__typename`. Each policy below
returns a `Copy` and a `Disc` on two cache-first calls with one network
request. An existing screen reading the same list directly from the store
can still miss if it needs more fields.

| Generated ID selections | Direct read requiring `Copy.id` | Direct read requiring both IDs |
| --- | --- | --- |
| Neither (custom scalar defaults) | Miss | Miss |
| `Copy: [id]`, `Disc: []` | Hit | Miss |
| `Copy: [id]`, `Disc: [id]` | Hit | Hit |

With the mixed policy, `ReadHoldings` caches both items as available.
`SetAvailability` with `value: false` returns both as borrowed. The next cache-first
read and the direct reader show the copy as borrowed but the disc as
available. Opting out leaves the disc embedded in the list.

Refreshing the wider query with `networkOnly` repairs both values and fills
in the missing ID. The old writer can still leave the disc stale on return.
Once the query and mutation both select the key, the next keyed write
updates both readers without another fetch.

The test uses the deprecated `Disc.id` to reproduce an existing reader's
requirements. Normalize an ID only when the schema guarantees stable,
unique identity for that type and the store uses the same key. If the
provider replaces an ID, migrate the store, readers and writers together.
Otherwise keep the item embedded and refresh its parent after edits.

## Review both sides of a union update

The [shelf query and mutation](../example/cache_union/shelf.graphql) share a
fragment on `ShelfEntry`. The [schema](../example/cache_union/schema.graphql)
deprecates `Book.id: Barcode!` in favor of `isbn`. A preview's `id: ID!` is
unique only within one response. Audit both operations from the repository root.

```sh
dart run fetch_quest validate --cache-operations --json --add-cache-keys \
  --schema example/cache_union/schema.graphql example/cache_union/shelf.graphql
```

In `cacheAudit.keys`, look for both `ReadShelf` and `ClearPins` under each key.
Automatic selection adds `Preview.id` (`default`) and skips `Book.id`
(`candidate`) because `Barcode` is a custom scalar. Expect zero risks and two
advisories for `Book.id`. The audit can't detect that reusing a preview ID
across requests could merge unrelated excerpts.

Configure the store to match books by ISBN and keep previews embedded in
their parent. Check the same policy in CI, then generate both operations.

```sh
dart run fetch_quest validate --cache-operations --json --add-cache-keys \
  --cache-key Book=isbn --cache-key Preview= \
  --fail-on-cache-risk --fail-on-cache-advice \
  --schema example/cache_union/schema.graphql example/cache_union/shelf.graphql
dart run fetch_quest generate --add-cache-keys --output .dart_tool/shelf.g.dart \
  --cache-key Book=isbn --cache-key Preview= \
  --schema example/cache_union/schema.graphql example/cache_union/shelf.graphql
```

Confirm that `Book.isbn` is `configured` and `Preview.id` is `disabled` for
both operations. Each wire document now requests `... on Book { isbn }`.
The typed book models still expose `title` and `pinned` without an `isbn` field.

`--fail-on-cache-advice` fails on unresolved custom ID advice. Deprecation
alone doesn't fail this check. With `add_cache_keys: true`, setting
`cache_keys: {Book: [id]}` can still add the deprecated field to both requests.
Use [`--fail-on-deprecated-cache-key`](validation.md#replace-a-deprecated-interface-key)
to catch that case, including deprecated IDs selected through an interface.

[Compare readers and writers](validation.md#compare-readers-and-writers)
with `dart run fetch_quest check-cache example/cache_union/shelf.fetch_quest.yaml`.
Include all manifests whose operations share this store in the same check.
After changing keys, refresh older entries before relying on cache-first reads.

## Connect package:graphql

Add `graphql` to your app if needed. Reuse your existing `GraphQLCache` or
create one for the current session.

```dart
import 'package:fetch_quest/cache.dart';
import 'package:fetch_quest/fetch_quest.dart';
import 'package:graphql/client.dart' show GraphQLCache;

import 'cache.g.dart';

Future<void> publish(GraphQLClient client, GraphQLCache store) async {
  final cache = GraphQLCacheAdapter(
    read: store.readQuery,
    write: store.writeQuery,
    onError: (failure) => print('Cache ${failure.name} failed'),
  );
  const query = CachedBook(id: '42');
  final before = await client.executeCached(query, cache: cache);
  print(before.dataOrThrow.book?.status.name);
  final edit = await client.executeCached(const PublishBook(id: '42'), cache: cache);
  print(edit.dataOrThrow.editBook.status.name);
  print(cache.read(query)?.book?.label);
}
```

Use a long-lived adapter for repeated calls. It keeps up to 64 parsed
documents. The store receives the operation name, parsed document, encoded
variables and raw JSON data. This lets it normalize aliases and fragments
and keeps custom scalar decoding in the generated client. To notify existing
`graphql` query watchers, use the existing client's `writeQuery` callback
so its query manager can rebroadcast changes.

## Connect Ferry

Add `ferry_cache` and `ferry_exec` as direct dependencies. Wrap the parsed
request in a JSON operation so the existing store can read and merge it.

```dart
import 'package:ferry_cache/ferry_cache.dart' as ferry;
import 'package:ferry_exec/ferry_exec.dart' show FetchPolicy, JsonOperationRequest;
import 'package:fetch_quest/cache.dart';

JsonOperationRequest asFerry(CacheRequest request) => JsonOperationRequest(
  operation: request.operation,
  vars: request.variables,
  context: request.context,
  fetchPolicy: FetchPolicy.CacheOnly,
);

GraphQLCacheAdapter adapt(ferry.Cache store) => GraphQLCacheAdapter(
  read: (request) => store.readQuery(asFerry(request)),
  write: (request, {required data}) => store.writeQuery(asFerry(request), data),
);
```

## Choose a policy

| Call | Query | Mutation |
| --- | --- | --- |
| `cache.read(query)` | Synchronous typed lookup, null on miss | Queries only |
| `executeCached` (default `CachePolicy.cacheFirst`) | Read first, fetch on miss | Always send |
| `policy: CachePolicy.networkOnly` | Always fetch and update the store | Always send |
| `policy: CachePolicy.noCache` | Bypass reads and writes | Bypass reads and writes |

Cache hits skip the transport, including the HTTP header callback. They have
no HTTP status, retry delay or extensions. Use a separate store for each
endpoint and user. Close the client and clear or discard that store on
sign-out. Closing prevents a late response from refilling the cache.

Callbacks are synchronous. Treat inputs as read-only. Return null for
incomplete queries. Store [custom scalars](scalars.md) in their JSON form.
For example, keep a timestamp as an ISO string when the generated decoder
expects a string. If a cached value fails to decode, the adapter reports
`CacheFailure.read` and `cache.read` returns null. A cache-first call then
fetches fresh data. If the network value also fails to decode, the client
throws `GraphQLProtocolException` and skips the write.

A write runs only after a successful decode of non-null data
without GraphQL errors or a failing HTTP status. Cache failures are
reported through `onError` without payloads or credentials. A failed
write leaves the server result intact and never repeats a mutation.

The store controls expiration, optimistic updates, list membership and
observer notifications. After creating or deleting an item, update or
invalidate affected lists in your store or refresh with `networkOnly`.
Subscription events do not update this cache automatically.

## Observe a write in an existing screen

When an existing `graphql` screen uses `watchQuery`, pass the owning
client’s `writeQuery` to `GraphQLCacheAdapter` and its cache’s `readQuery`
for reads. Writing through the client schedules a rebroadcast. Direct store
writes can update normalized records without scheduling a UI notification.

Run `dart run tool/check_cache.dart` from a checkout. The
[interoperability fixture](../tool/cache_interop/cache_test.dart.in) uses
graphql 5.2.4, ferry_cache 0.10.2 and ferry_exec 0.8.0. Its 17 tests include
an existing cache-only graphql watcher that sees an updated title after
one mutation and no network read. Both stores reject a missing unconditional
nullable field before a write, accept an explicit null, and serve it from
cache on the next read. Ferry store tests cover reads and writes only.
Test notification behavior separately with your own app’s listeners.
