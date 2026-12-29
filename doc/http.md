# Authentication, response status and timeouts for GraphQL over HTTP

Run `dart run example/authenticated.dart` from the repository root. The [example](../example/authenticated.dart) makes two simultaneous reads and one edit using the generated [book operations](../example/books.graphql) and an injected HTTP client. Everything runs offline.

Fetch Quest sends the JSON body as UTF-8 bytes with `Content-Type: application/json`.
For a server that explicitly requires the charset parameter, pass
`headers: const {'Content-Type': 'application/json; charset=utf-8'}`.
An HTTP 415 response does not trigger a retry.

## Read credentials at request time

```dart
GraphQLClient createClient(Uri endpoint, Future<String> Function() readToken) {
  return GraphQLClient.http(
    endpoint,
    headers: const {'Accept-Language': 'en'},
    requestHeaders: (request) async => {
      'Authorization': 'Bearer ${await readToken()}',
      if (request.operationName case final name?) 'X-Operation-Name': name,
    },
    requestTimeout: const Duration(seconds: 15),
  );
}
```

Pass a function that returns a valid token for the current session. Use your provider's refresh logic and an HTTPS endpoint. The callback runs once per valid request, after JSON encoding and before the POST. It sees the operation document, optional operation name and variables. Keep credentials out of variables, diagnostics and error messages.

The constructor copies `headers` once. The result of `requestHeaders` overrides matching names for that operation, ignoring case. Every call starts from the original defaults. To sign out, dispose the session client and create a new one. Avoid storing a short-lived token in the static defaults.

The [example's SessionHeaders](../example/authenticated.dart) shares a single in-flight lookup among concurrent operations. Once it finishes, the next operation asks the provider again. Use separate instances for different accounts. If token acquisition fails, the request fails before it reaches the network. A later call can try a new lookup.

For subscriptions, configure [upgrade headers or connection parameters](subscriptions.md#native-upgrade-headers-and-reconnects) separately.

## Read the HTTP status

For a query or mutation sent through `GraphQLClient.http`, read `statusCode` alongside the GraphQL errors. A response with the media type `application/graphql-response+json` can carry a GraphQL error even on HTTP 401 or 503.

Fetch Quest matches response header names and media types case-insensitively, including when you supply an HTTP client. Media type parameters such as `charset=utf-8` are allowed.

For a non-2xx response, Fetch Quest only decodes the body when `package:http` parses a single `Content-Type` as `application/graphql-response+json`. A missing, unparseable or repeated field (including comma-joined values) or another media type such as `application/json` produces a `GraphQLTransportException`. Redirects always fail. Invalid JSON in a GraphQL response produces a `GraphQLProtocolException`.

```dart
final result = await client.execute(const GetBook(id: '42'));
final title = result.mapData((data) => data.book?.label);
if (title.statusCode == 401) {
  print('Check the current session.');
} else if (title.data case final label?) {
  print(label);
}
```

Both `executeRaw` and `execute` retain the status. It survives `mapData` and is available on the `GraphQLResponseException` thrown by `dataOrThrow`. A 200 response can still contain GraphQL errors or partial data.

If the HTTP client returned response headers before a failure, `GraphQLTransportException.statusCode` and `GraphQLProtocolException.statusCode` retain the status even when the body times out, is interrupted or fails to decode. A status from a failed credential lookup belongs to that lookup alone. The status is null before a response arrives, for subscription events and for results from custom transports.

## Check when the server suggests trying again

On an HTTP transport failure such as a 429 or 503, check
`GraphQLTransportException.retryAfter`. For example, a query screen can
tell the user when to refresh.

```dart
try {
  await client.execute(const GetBook(id: '42'));
} on GraphQLTransportException catch (error) {
  final delay = error.retryAfter;
  if (delay == null || delay == Duration.zero) rethrow;
  final seconds = (delay.inMicroseconds / Duration.microsecondsPerSecond).ceil();
  print('Wait at least $seconds seconds before refreshing.');
}
```

Fetch Quest reads a single [`Retry-After` field](https://www.rfc-editor.org/rfc/rfc9110.html#section-10.2.3)
as whole seconds or an HTTP date. It measures the delay when the response
headers arrive, using the device clock for dates. A past date gives
`Duration.zero`. Missing, repeated or malformed fields and delays larger
than 2⁵³ − 1 microseconds give `null`. A browser may hide the field unless
the server exposes it to the requesting origin.

Read `retryAfter` on a `GraphQLResult` or on a transport, protocol or
response exception. Only the parsed duration is retained. The delay
survives a response body timeout, interruption or decoding failure.
For example, a 503 with a valid GraphQL error body can return a result
with both `errors` and `retryAfter`. The delay survives `mapData` and
participates in result equality. Fetch Quest never retries an HTTP POST.
Check whether a mutation took effect before sending it again.

## Choose a deadline

```dart
final result = await client.execute(
  const GetBook(id: '42'),
  timeout: const Duration(seconds: 5),
);

for (final error in result.errors) {
  print(error.message);
}
if (result.data?.book case final book?) print(book.label);
```

`execute`, `executeRaw` and [`watchQuery`](../README.md#refresh-a-query-on-events) accept a positive `timeout` that overrides the client's `requestTimeout`. Each refresh gets its own deadline. Omitting both leaves the operation without a Fetch Quest deadline. The deadline covers asynchronous header lookup, network I/O and reading the response body. It cannot interrupt synchronous Dart code. It does not apply to subscription streams.

When a deadline expires, the client throws a `GraphQLTransportException` with a `TimeoutException` cause. Check its `timeoutPhase` before deciding how to recover from a failed mutation.

| `GraphQLTimeoutPhase` | What happened |
| --- | --- |
| `requestHeaders` | Fetch Quest was waiting for headers. It did not start a POST, even if credentials arrived later. |
| `http` | Fetch Quest handed the request to the HTTP client. The server may already have applied the change. Check the server state before repeating an edit. |
| `transport` | A custom transport was running. Consult its delivery and cancellation behavior. |

For other failures, `timeoutPhase` is null. A timeout raised by an injected client or credential provider follows its own error handling.

All HTTP calls go through `Client.send`. Timed calls and watched queries use an [AbortableRequest](https://pub.dev/documentation/http/latest/http/AbortableRequest-class.html). Put client-specific behavior in `send` when extending `http.BaseClient`. Close an injected HTTP client yourself when its owner is finished. A custom `GraphQLTransport` can observe `request.abortTrigger` to stop I/O and check `request.isAborted` before sending. A transport that ignores this signal may continue working after cancellation or timeout.

## Classify a transport failure

Use `failureKind` for telemetry when you need to understand a failed request
without logging endpoint URLs, credentials or response bodies.

```dart
Map<String, Object> transportFields(GraphQLTransportException error) => {
  'kind': error.failureKind.name,
  'stage': ?error.requestStage?.name,
  'timeoutPhase': ?error.timeoutPhase?.name,
  'status': ?error.statusCode,
};
```

| `GraphQLTransportFailureKind` | What Fetch Quest observed |
| --- | --- |
| `timeout` | A request or WebSocket deadline expired, or an external provider raised a `TimeoutException`. |
| `socket` | A native socket failure, including when the HTTP client also identifies it as a client error. |
| `tls` | A native TLS failure such as a failed handshake. |
| `client` | The HTTP client reported a generic `ClientException`. |
| `other` | No recognized cause was available. Check `statusCode` and `closeCode` for a server rejection. |

A timeout from a credential provider can occur before a POST. Use
`timeoutPhase` to identify a Fetch Quest request deadline and `requestStage`
to check delivery. A browser may hide the underlying network error. The
classifier uses types and leaves error text and nested requests alone.
The original `cause` can contain sensitive data. The category alone cannot
tell you whether a retry is safe.

## How far did the request get?

Both `GraphQLTransportException` and `GraphQLProtocolException` expose `requestStage`. This is useful for mutations where a second POST could create a duplicate.

| Stage | What Fetch Quest observed |
| --- | --- |
| `beforeSend` | Input encoding or header preparation failed. Fetch Quest did not hand the operation to the HTTP client. An error from a credential lookup belongs to that lookup and is available as `cause`. |
| `inFlight` | Fetch Quest called `send`, which had yet to return a response. The request might have failed to connect, or the server might already have processed it. |
| `response` | Fetch Quest received a response. It may have an unsuccessful status, an interrupted body, invalid JSON or a typed decoding error. |
| `null` | No stage information is available, for example when a custom transport times out. |

The stage describes delivery as observed by the client. A response alone cannot establish whether a write succeeded. If the outcome is uncertain, reconcile with the server before resubmitting it. Use `timeoutPhase` separately to check which part of the operation exceeded the deadline.

### Can I submit the edit again?

Run `dart run example/mutation_outcome.dart` from the repository root. The [offline example](../example/mutation_outcome.dart) attempts `EditBook` once. To check a lost reply, it runs `GetBook` with the same book ID and a separate five-second deadline. It never replays the edit. The reported stage and HTTP status describe the original mutation.

This server advances a book's revision on each edit. Save the draft's revision
before submitting. Both operations select `id`, `revision` and `status` through
the same fragment. Even a published book could come from a stale replica.
Require a newer revision for the same book before accepting its state.

Import `package:fetch_quest/reconciliation.dart` to opt in. Regenerate your client so the write implements `GraphQLMutation<T>`. Pass a generated query for the same entity and supply your server's rejection policy. In this example the server guarantees that `GRAPHQL_VALIDATION_FAILED` means execution never started. A generic error or a null result can also follow a committed write, so only classify a response as rejected when your API guarantees it.

```dart
const edit = EditBook(
  id: '42',
  patch: BookPatch(status: Optional.value(Status.PUBLISHED)),
);
const previousRevision = 7; // From the draft being edited.
bool published(FragmentBookSummary? book) {
  final revision = book?.revision;
  return book != null &&
      book.id == edit.id &&
      book.status == Status.PUBLISHED &&
      revision != null &&
      revision > previousRevision;
}

final outcome = await reconcileMutation(
  client,
  edit,
  query: GetBook(id: edit.id),
  isRejected: (result) =>
      result.data == null &&
      result.errors.any(
        (error) => error.extensions?['code'] == 'GRAPHQL_VALIDATION_FAILED',
      ),
  confirms: (data) => published(data.editBook),
  matches: (data) => published(data.book),
  writeTimeout: const Duration(seconds: 15),
  readTimeout: const Duration(seconds: 5),
);
```

The write uses the client's deadline unless you override it. The query gets a fresh deadline, five seconds by default. Allow time for both steps. A timeout on the combined future can hide the query result while the operation continues.

Switch on `outcome.state`. Only `MutationState.confirmed` acknowledges the write. The helper skips the query for `confirmed`, `notSent` and `rejected`. Both success predicates require non-null data, no GraphQL errors and a 2xx status when available. Keep the predicates free of side effects. Exceptions they throw propagate to the caller.

An ambiguous write normally gets one recovery query. HTTP 429 or a positive
`Retry-After` delay returns `MutationState.uncertain` with `outcome.read == null`
immediately. Keep the edit pending. Use `outcome.write.retryAfter` to schedule
a later query, or apply your own backoff if a 429 provides no delay. A rate
limit alone cannot tell you whether the write took effect. If the recovery
query itself failed, check `outcome.read?.retryAfter` for its separate delay.

If closing the session client prevents an immediate query from starting
or completing, the uncertain outcome retains the write evidence. Its
`read` is null and `canRecover` is false. Check `canRecover` before
scheduling a delayed query.

Inspect `outcome.write` and the optional `outcome.read` separately. Each retains the typed `result` with any GraphQL errors or the original transport or protocol `exception`, along with its own `stage` and `statusCode`. Treat these payloads as sensitive.

| Scenario | Stage | Mock writes | Recovery read | Caller action |
| --- | --- | --- | --- | --- |
| Session expired during header lookup | `beforeSend` | 0 | Skipped | Sign in and let the user submit again. |
| Validation rejected the edit | `response` | 0 | Skipped | Fix the request. |
| HTTP 429 with `Retry-After: 30` | `response` | 0 | Skipped | Check the book after 30 seconds. |
| Connection refused | `inFlight` | 0 | Draft | Keep the edit pending. |
| Reply lost or timed out after the write | `inFlight` | 1 | Published | Show the current state. |
| Reply lost and replica behind | `inFlight` | 1 | Published at an older revision | Keep the edit pending. |
| Incomplete JSON with HTTP 200 | `response` | 1 | Published | Show the current state. |
| Mutation confirms publication | `response` | 1 | Skipped | Acknowledge the edit. |

The refused connection and lost reply both produce the same `http.ClientException`. Only the mock knows how many writes happened. A successful read of the matching published book lets the app show its current state. Another writer could have published it, so avoid crediting the user or triggering one-time side effects from that read.

A draft may be stale or the original write may still be running. A different book ID, a missing or unchanged revision, partial GraphQL errors, missing data, an unsuccessful HTTP status or a failed read also leave the outcome uncertain. Keep the edit pending. For a definitive answer, look up an operation receipt if your API supports one. If the server supports idempotency keys, follow its replay rules and reuse the original key for the same edit.

### Schedule one delayed read

When `outcome.canRecover` is true, reuse the same `GraphQLClient` instance,
book ID and revision check. Listening with another client reports a
`StateError` without sending a request. The original client can still
perform the read. Closing that client makes `canRecover` false.

Import `dart:async` for `StreamSubscription`. Listening starts the full
positive `Retry-After` delay. For a 429 with no positive delay, choose a
fallback that fits your server's rate limits.

```dart
StreamSubscription<MutationOutcome<EditBookData, GetBookData>>? pending;
if (outcome.canRecover) {
  final recovery = outcome.recoverAfterBackoff(
    client,
    query: GetBook(id: edit.id),
    matches: (data) => published(data.book),
    fallbackBackoff: const Duration(seconds: 30),
    readTimeout: const Duration(seconds: 5),
  );
  pending = recovery.listen((checked) {
    // checked.write retains the original response or exception.
    if (checked.state == MutationState.observed) {
      print('The book is now published.');
    } else {
      print('Pending.');
    }
  });
}

// Keep pending in the session and call this before switching accounts.
Future<void> signOut() async {
  await pending?.cancel();
  client.close();
}
```

The read deadline starts after the wait. Both durations must be positive.
The first eligible listener claims the one read, even if canceled. Listening
on an ineligible outcome reports a `StateError`. A failed read leaves the
write uncertain and records the failure in `checked.read`. No further
requests are scheduled. Exceptions from your predicate are stream errors.

Canceling stops the timer or signals the in-flight query to abort and
discards late replies. Closing the client also ends a pending recovery.
A server may already have received the request. Cancellation cannot undo
the original edit. Keep credentials scoped to the session and check that
the session is still active after awaiting the original mutation.

Run [`dart run example/delayed_read.dart`](../example/delayed_read.dart)
offline. A matching book with a GraphQL error still leaves the edit pending.
When the read itself returns 429, the example shows a 45-second wait before
manual refresh using `checked.read?.retryAfter`. It never repeats the edit.

The example signs out while waiting for credentials. It cancels the
`StreamIterator` to end a pending `moveNext()` and closes the session client.
Each account gets a separate client, token source and message. Render the
active account's message even when both accounts are editing book 42.

## Decide how to handle failures

- The client requests that the transport disable automatic redirects. Use the canonical endpoint. If the transport exposes HTTP 301, 302, 303, 307 or 308, the exception includes the status and a hint to check the URL. A browser can block the redirect before the client receives its status.
- Each HTTP `execute` call sends at most one POST through Fetch Quest. If your HTTP client has its own retry middleware, check whether it can replay a mutation.
- An ordinary HTTP 401 is a transport error. A response with the `application/graphql-response+json` media type is decoded even on a non-success status. Check the GraphQL errors and extensions your server uses to signal an expired session.
- A successful HTTP exchange may include both usable data and GraphQL errors. The example displays each error. For an edit, check the operation's success field and any errors before committing local changes.
- A malformed envelope or invalid typed response throws `GraphQLProtocolException`. Log only information that is safe to disclose. Underlying causes can contain request or response data.
