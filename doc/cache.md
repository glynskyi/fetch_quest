# Use a normalized GraphQL cache

Fetch Quest can read and update the same entities as an existing
[graphql](https://pub.dev/packages/graphql) or
[Ferry](https://pub.dev/packages/ferry_cache) client. Your app owns the store.
Calls to `execute`, `watchQuery`, `subscribe` and mutation reconciliation keep
their existing behavior. Import `package:fetch_quest/cache.dart` and call
`executeCached` to opt in per operation.

## Select the entity key

Use the key expected by your store. For the default Book example, include
`__typename` and `id` in both selections. Fetch Quest sends the document as
written. Include any extra key fields your store requires.

```graphql
query CachedBook($id: ID!) {
  book(id: $id) { __typename id label: title status }
}

mutation PublishBook($id: ID!) {
  editBook(id: $id, patch: {status: PUBLISHED}) { __typename id status }
}
```

Generate both operations from [cache.graphql](../example/cache.graphql).
From the repository root, run the [offline example](../example/cache.dart)
with `dart run example/cache.dart`. The query returns the title and draft
status. The mutation publishes book 42 and returns its ID and status. The
next query reads the existing title with the new status without a third POST.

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

Run `dart run tool/check_cache.dart` in the repository to exercise both stores
with an existing query, a different selection and a generated mutation.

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
incomplete queries. A thrown read or a failed cached decode falls back to
the network. A write runs only after a successful decode of non-null data
without GraphQL errors or a failing HTTP status. Cache failures are
reported through `onError` without payloads or credentials. A failed
write leaves the server result intact and never repeats a mutation.

The store controls expiration, optimistic updates, list membership and
observer notifications. After creating or deleting an item, update or
invalidate affected lists in your store or refresh with `networkOnly`.
Subscription events do not update this cache automatically.
