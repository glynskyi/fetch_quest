## 0.0.4

- Check native WebSocket connections with `pingInterval`. Restore a subscription's reconnect schedule after a stable connection with `resetRetriesAfter`. Both options are off by default.
- Read fresh headers before each HTTP operation with `requestHeaders`. Set a client-wide `requestTimeout` or override it with `timeout` on a typed or raw operation. Custom transports can observe `GraphQLRequest.abortTrigger`.
- Use `GraphQLTransportException.timeoutPhase` to distinguish a deadline that expired before the POST from one that expired after calling the HTTP client.
- Reduce work in the compiler when merging selections and allocating Dart identifiers. Both benchmark workloads generate the same output as 0.0.3.
- Add an offline [authentication example](https://github.com/glynskyi/fetch_quest/blob/main/example/authenticated.dart) and a [Flutter example](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) chart of GraphQL union results using ktx 2.0.

Existing clients keep their defaults. See the [migration guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md#upgrade-to-fetch-quest-004) for HTTP client overrides and browser limits.

## 0.0.3

- Generate shared read-only fragment interfaces, including nested objects and lists. Operations with unconditional spreads can reuse a typed mapper.
- Add `--unknown-enums preserve` and `UnknownEnumPolicy.preserve` for forward-compatible enum decoding. The existing strict policy stays the default.
- Support native WebSocket upgrade headers and finite, opt-in reconnect delays. Refresh credentials before each attempt and cancel pending retries when a listener stops.
- Validate built-in schema directive arguments, locations and duplicate uses. Schemas that explicitly set a null deprecation reason must omit the argument or provide a string.
- Add runnable fragment and enum examples, migration notes and a link to the live Flutter example on GitHub.

Regenerate after upgrading. The [migration guide](https://github.com/glynskyi/fetch_quest/blob/main/doc/migration.md) covers name collisions, opt-in API changes and existing WebSocket adapters.

## 0.0.2

- Lower the Flutter minimum to 3.50.0. The Dart minimum stays at 3.14.0.
- Validate SDL extensions, interface contracts, possible fragment spreads, subscription roots and nested response shapes. Invalid schemas accepted by 0.0.1 may now fail validation.
- Generate sealed response classes for interfaces and unions. Select a collision-safe type discriminator and preserve unrecognized variants. Support conditional fields and fragments with `@skip` and `@include`.
- Configure custom scalar codecs with `--scalars` or `ScalarMapping`, including Dart extension types, nested lists and nullable inputs.
- Execute typed and raw subscriptions over `graphql-transport-ws` or an injected stream transport. Support connection parameters, timeouts and cancellation.
- Add an offline catalog example, migration guidance and separate emission benchmarks.

Regenerate checked-in Dart files when upgrading. Existing query and mutation calls still use `execute`.

## 0.0.1

- Require Dart 3.14 and Flutter 3.50.4 or later.
- Validate named GraphQL queries and mutations against local schema SDL.
- Generate typed Dart operation constructors, response models, input objects and enums with correct list and item nullability.
- Share fragments across files and preserve omitted, null and defaulted inputs.
- Execute generated operations and raw GraphQL text over HTTP, including partial responses with errors.
- Check generated libraries for stale output with the CLI and measure validation, generation and decoding with a standalone benchmark.
