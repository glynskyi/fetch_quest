# Migrate one GraphQL operation

## Find the boundary

Inspect the app's dependency graph, `build.yaml`, schema, documents, generated imports and call sites. Separate the **generator** from the **client**, **store** and **UI**. A project can use graphql_codegen for models and graphql_flutter for everything else. Keep working layers in place.

Pick a named, read-only query behind an existing repository method. Record its variables, response mapper, auth, cache policy, loading/error states and tests. Preserve that method's public contract. Start with a synthetic fixture or a sanitized existing test, then change one caller. Keep the old implementation selectable until the new one passes.

With core 1.0.2 or later and two valid manifests, run `dart run fetch_quest compare-operations before/api.fetch_quest.yaml after/api.fetch_quest.yaml --json` with their actual paths. On core 1.0.3 or later, add `--compare-defaults` and review `changedDefaults` for changes in omitted input behavior. With core 1.0.4 or later add `--compare-outputs` as well. Check paths such as `titles(first:)` for omitted arguments and inspect the old and new types of selected fields. Exercise affected decoders, lists and enum or union branches. Distinguish blocking changes (exit 1) from invalid projects (exit 2). Review changed required variables and nested inputs at each affected caller. A document-only change still needs fixture and persisted request checks.

## Generate alongside the old code

Follow [setup](setup.md) for the installed version. Reuse the local schema and operation with every transitive fragment. Keep separate endpoints in separate libraries. Reserve a fresh output such as `lib/api.fetch_quest.dart`. Keep the old generated files and give each import a prefix.

- **[graphql_codegen](https://pub.dev/packages/graphql_codegen)**. Leave its document globs, clients and scalar options intact. Merge the Fetch Quest builder into the existing target with `generate_for: ['lib/api.fetch_quest.yaml']`. The two builders read different inputs. If the generators require incompatible versions of `build`, use the standalone Fetch Quest CLI without adding its builder. Never force a shared version through an override.
- **Handwritten clients**. Extract the named document, including fragments assembled at runtime. Keep variables separate. You can keep the existing HTTP stack and call `query.decode(data)` on its validated data map while preserving error handling. Compare the sent document, operation name and JSON variables. Confirm persisted operation or allowlist changes before switching traffic.

### Translate the old configuration

| Existing setting or behavior | Fetch Quest decision |
| --- | --- |
| `assetsPath`, scopes, multiple endpoints | Separate the schema from the operation globs. Use one manifest per schema. A pilot manifest checks only its documents. Keep the existing whole-app check or run a second validation over the complete set. |
| Generated output folders, imports | Each manifest writes a sibling library. Change only the selected caller's import. Use a CLI output path when layout requires it. |
| Scalar converters and enum fallbacks | Port the actual codec signature, units and wire representation. Verify unknown enum values explicitly. A catch-all value can lose its original spelling. |
| `addTypename`, cache IDs, persisted queries | Compare serialized requests. Decide on explicit selections or matching `add_cache_keys` and `cache_keys` settings. Re-register changed hashes before sending them. |
| Generated hooks, providers or client extensions | Keep existing UI state and lifecycle. Write a repository adapter for the selected read. No automatic widget migration is implied. |

### Keep a graphql client and its original document

For a project with `graphql` and `graphql_codegen`, move only variables and response decoding first. This example assumes the existing query is named GetBook, with a required ID and the two policies shown. Copy the original fetch and error policies, context, headers, operation name and any other options used by the app. Preserve the legacy path for rollback.

```dart
import 'package:graphql/client.dart' as gql;
import 'api.fetch_quest.dart' as api;
import 'books/query.graphql.dart' as legacy;

Future<gql.QueryResult<api.GetBookData>> read(gql.GraphQLClient client, String id) {
  final op = api.GetBook(id: id);
  return client.query(
    gql.QueryOptions<api.GetBookData>(
      document: legacy.documentNodeQueryGetBook,
      variables: op.variables,
      parserFn: op.decode,
      fetchPolicy: gql.FetchPolicy.noCache,
      errorPolicy: gql.ErrorPolicy.all,
    ),
  );
}
```

Read `result.parsedData` and `result.exception` as before. In a graphql 5.2.4 trial, the original document included automatic `__typename` selections and serialized `operationName` was null for a named operation. Hardcoding the generated name would have changed the request. Verify the outgoing body in a mock. Retain the old document until a wire comparison passes.

## Prove the request and response

For a `GetBook` query selecting `book(id: $id) { label: title }`, compare the inputs in a test. Substitute the project's generated names and fixture. `data` here is the decoded inner data map, excluding the GraphQL envelope.

```dart
import 'package:fetch_quest/fetch_quest.dart' as fq;
import 'api.fetch_quest.dart' as api;
import 'books/books.graphql.dart' as legacy;

void compareBook(Map<String, dynamic> data) {
  const query = api.GetBook(id: '42');
  final before = legacy.Variables$Query$GetBook(id: '42').toJson();
  assert(fq.deepEquals(query.variables, before));
  final previous = legacy.Query$GetBook.fromJson(data);
  assert(query.decode(data).book?.label == previous.book?.label);
}
```

Run assertions in tests with assertions enabled or use the project's matchers. Supply every field each decoder expects, including any legacy `__typename`. Pass the same raw fixture to both decoders. Serializing the old model first can lose unknown enum strings.

With the graphql_codegen client extension, replace the repository's `oldClient.query$GetBook(options)` call and `result.parsedData` access with a typed read. Keep exception mapping at the repository boundary.

```dart
Future<fq.GraphQLResult<String?>> preview(fq.GraphQLClient client, String id) async {
  final result = await client.execute(api.GetBook(id: id));
  return result.mapData((data) => data.book?.label);
}
```

`mapData` preserves GraphQL errors and response metadata. Test useful partial data, a missing book and total failure separately. Use `dataOrThrow` only when any GraphQL error or null data should fail. It throws `GraphQLResponseException`, including for a mapped null. Handle `GraphQLTransportException` and `GraphQLProtocolException` separately. Adapt generated fragment interfaces to existing domain types. Rebuild values where legacy code depends on generated `copyWith`.

## Move a write only after comparing variables

Compare complete nested JSON maps offline. For a nullable input field, omitted and explicit null have different wire semantics.

| Intent | Fetch Quest input |
| --- | --- |
| Allow omission or a schema default | Omit the optional argument or use `const fq.Optional.absent()` |
| Explicitly clear a nullable value | `const fq.Optional.value(null)` |
| Set an empty list | `const fq.Optional.value([])` |
| Omit a null form value | `fq.Optional.ifNotNull(value)` only if null means unchanged |

Also test zero, false and nested lists. Preserve scalar wire formats and import paths relative to the generated library. For nullable custom inputs review `validate --audit-scalars` and set `rejectNullEncoding: true` on mappings where failed encoding must never clear a field. Test invalid values separately from deliberate nulls. Verify enum policy against future server values. The default rejects unknown values. `unknown_enums: preserve` changes the Dart types and requires fallback handling.

Route each mutation through **one** client. After a lost or malformed reply, read back authoritative state before any retry. Switching back to the old writer must never replay an uncertain write.

## Preserve the runtime features the app uses

- **[graphql_flutter](https://pub.dev/packages/graphql_flutter) and graphql**. Keep providers, hooks and widgets for unmigrated screens. Map loading, pagination, refetch, optimistic changes and errors explicitly. `execute` returns one result. `watchQuery(query, refreshOn: signals)` refetches on events. It does not subscribe to store changes.
- **[Ferry](https://pub.dev/documentation/ferry/latest/ferry/Client/request.html)**. Inspect every `client.request(request)` stream consumer. Preserve cached then network emissions, request IDs, optimistic updates and pagination where used. Keep the Ferry path until tests demonstrate equivalent behavior. Avoid silently replacing a stream with a single future.
- **Shared store**. Import `package:fetch_quest/cache.dart` and opt into `client.executeCached(query, cache: adapter)`. For graphql use `GraphQLCacheAdapter(read: store.readQuery, write: store.writeQuery)`. Use the legacy client's `writeQuery` when existing watchers need rebroadcasts. For Ferry see the adapter below. Isolate stores by account and endpoint.
- **Cache parity**. Run `dart run fetch_quest validate --config lib/api.fetch_quest.yaml --cache-operations --json`. Select `__typename` and stable entity keys on both readers and writers, including every union member, or set `add_cache_keys: true` and review changed persisted documents. Review disabled keys even if validation passes. Use `CachePolicy.networkOnly` to refresh stale reads.
- **Auth and subscriptions**. Match HTTP middleware with per-request `requestHeaders` or retain the existing transport. WebSocket credentials are separate. Verify `graphql-transport-ws` before using the built-in transport. Test `client.subscribe(operation)` with cancellation, token renewal, reconnect and late events via loopback. Subscription events do not populate the store automatically. Cancel listeners and close session-owned resources at sign-out.

### Optional Ferry adapter

Declare `ferry_cache` and `ferry_exec` as direct dependencies for this approach. Feed the existing store raw JSON. Keep one adapter per store and let the existing client own observer updates.

```dart
import 'package:ferry_cache/ferry_cache.dart' as ferry;
import 'package:ferry_exec/ferry_exec.dart' show FetchPolicy, JsonOperationRequest;
import 'package:fetch_quest/cache.dart';

GraphQLCacheAdapter fromFerry(ferry.Cache store) {
  JsonOperationRequest convert(CacheRequest request) => JsonOperationRequest(
    operation: request.operation,
    vars: request.variables,
    context: request.context,
    fetchPolicy: FetchPolicy.CacheOnly,
  );
  return GraphQLCacheAdapter(
    read: (request) => store.readQuery(convert(request)),
    write: (request, {required data}) => store.writeQuery(convert(request), data),
  );
}
```

For either adapter, start with an empty store and make two identical cache-first reads. Return only requested fields from the mock server. Expect one network request. Two successful decodes can hide two cache misses. Then mutate once and compare both clients' reads for stale fields.

## Cut over and retain rollback

Run both generators' freshness checks where available, analyze generated and handwritten code, and run the project's repository, widget and integration tests. Compare request counts, partial errors, account isolation and stale reads. Keep incompatible operations on the old path. Record which caller can switch back and how to refresh affected cache entries. Retire only unused dependencies and generated outputs after checking imports, exports, builders and CI across the workspace.

## Review a 1.0 cutover

- Run `validate --json --cache-origins --operation-hashes` before and after the change with the same 1.0 CLI. Review readers, writers, changed hashes and disabled keys. A persisted operation registry may need updating.
- Restore intentionally nullable fields as explicit nulls in sparse mocks, including subscription payloads. Treat a missing unconditional key as a malformed reply. Confirm a stale cache entry triggers one refresh. Do not mask an incomplete server response in production.
- Verify old generated code first. Regenerate and analyze real callers. Copy decoded lists before editing and review suffixed Dart identifiers. Cancel listeners, close the previous client and guard delayed results with the session identity. Keep an executable rollback test.
