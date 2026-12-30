# Fetch Quest release plan

Fetch Quest starts with a local GraphQL schema and the operations an application actually sends. Each milestone delivers a usable workflow with examples, tests and measurements. The milestones do not measure conformance to a percentage of the GraphQL specification.

| Milestone | Scope | Evidence before release |
| --- | --- | --- |
| 1 · 0.0.1 | Parse SDL and named queries and mutations, validate the supported subset, generate typed Dart operations and models, execute text and typed HTTP requests. | Compile a generated app for VM and web. Exercise defaulted and nullable inputs, merged fragments, errors alongside data and stale output. Record generation and decoding throughput. |
| 2 · [0.0.2](release-0.0.2.md) | Add interface and union selections, sealed response variants, conditional fields, schema extensions, configurable scalar codecs and WebSocket subscriptions. | Verify possible spreads, future runtime types, omitted selections, scalar round trips and cancellation against a local protocol server. |
| 3 · [0.0.3](release-0.0.3.md) | Share named fragment interfaces, preserve future enum values on request and refresh native credentials on bounded reconnects. | Compile multiple operations against one Dart mapper, decode a future enum and force a socket disconnect with fresh credentials. |
| 4 · [0.0.4](release-0.0.4.md) | Add native WebSocket pings, retry recovery, dynamic HTTP headers and operation timeouts. Reduce the cost of generating Dart. | Simulate a silent peer, force repeated disconnects, abort a stalled POST and compare output and timing with 0.0.3. |
| 5 · [0.0.5](release-0.0.5.md) | Support repeated reconnect delays, map partial responses and reuse schema indexes during generation. | Disconnect repeatedly, cancel during backoff, preserve multiple errors and compare generated source with 0.0.4. |
| 6 · [0.0.6](build_runner.md) | Share manifests and generation between the CLI and the optional build_runner adapter. | Compare output bytes, edit schemas and shared fragments, add and delete operations, and verify stale output checks with build 4 and 5. |
| 7 · [0.0.7](http.md) | Make partial results, omitted inputs and failed mutations easier to handle. Generate enum JSON helpers and code that passes strict Dart analysis. | Verify input parity, partial decoder failures, request stages, WebSocket error formats and generated libraries under both enum policies. |
| 8 · [0.0.8](subscriptions.md#reconcile-after-reconnecting) | Preserve HTTP status, signal resubscription, respect conditional type names and validate numeric inputs and results. Report operation and fragment counts. | Interrupt response bodies, reconnect quiet feeds, decode guarded variants, check numeric boundaries and restore edited aliases in both build workflows. |
| 9 · [0.0.9](discovery.md) | Show a GraphQL query beside its Dart call and clarify transport support. | Compare default pub.dev searches after indexing and run the offline examples. |
| 10 · [0.0.10](build_runner.md) | Normalize finder paths, diagnose stale output and demonstrate uncertain mutation outcomes. | Verify an older generated client with unchanged inputs, check both generation workflows, and simulate a refused connection and a lost reply. |
| 11 · [0.0.11](subscriptions.md#reconcile-after-reconnecting) | Refresh individual subscriptions and migrate one operation at a time. | Reconnect one of two identical subscriptions, race refreshes against updates, and repair missing or reformatted output with both build APIs. |
| 12 · [0.0.12](migration.md#run-both-generators-in-one-build) | Adapt callback-based subscription links, merge timestamped readings after reconnect and run two GraphQL generators together. | Check listener isolation on loopback, race snapshots against live updates and compare query decoding and mutation payloads with graphql_codegen. |
| 13 · [0.0.13](../README.md#refresh-a-query-on-events) | Refresh generated queries on stream events and distinguish them from mutations in Dart. | Test bursts, timeout recovery and cancellation. Read a public GitHub pull request on demand and subscribe to Oslo transit updates over WebSocket. |
| 14 · [0.0.14](subscriptions.md#combine-a-subscription-with-a-snapshot) | Combine subscriptions with snapshots, validate custom directives and supply strict calendar codecs. | Race delayed reads against newer events, verify date boundaries, bound fragment merging and check a lost mutation reply without resending the edit. |
| 15 · [0.0.15](http.md#can-i-submit-the-edit-again) | Compare generated values by content, reconcile uncertain mutations with one bounded query and adapt strict codecs to existing calendar models. | Check both request attempts, reject invalid calendar fields, and race mixed-age readings across a real loopback reconnect through cancellation. |
| 16 · [0.0.16](public-apis.md) | Generate typed OneOf inputs, read local introspection JSON and explain schema and redirect failures. | Compare the 20 public API snapshots with 0.0.15, reject empty choices, check typed variables in both workflows and measure large model comparisons. |
| 17 · [0.0.17](scalars.md#prevent-accidental-clears) | Report scalar encoding failures by input path and let callers guard nullable fields. | Toggle OneOf metadata in both build APIs, restore a calendar cache entry and sign out during a pending snapshot. |
| 18 · [0.0.18](scalars.md#audit-nullable-inputs) | Audit nullable scalar inputs before sending updates. | Traverse recursive inputs, switch scalar policy in both build APIs, correct an invalid submission and benchmark 512 patches. |
| 19 · [0.0.19](scalars.md#json-validation-report) | Diagnose malformed enum defaults, send plain JSON media types and group scalar findings for CI. | Verify SDL and introspection defaults, guard a nullable field and replay 100 distinct schemas. |
| 20 · [0.0.20](validation.md) | Report validation errors by code and location, compare scalar paths in CI and isolate failures in the public API suite. | Check nested defaults in SDL and introspection JSON, move a risk without changing the count and replay unaffected cases after a failure. |
| 21 · [0.0.21](validation.md#find-an-obsolete-scalar-mapping) | Identify YAML scalar keys, show how to switch subscription accounts and explain suppressed public requests. | Verify line and column in both workflows, finish an old credential lookup during a new session and check metadata and cache reporting. |
| 22 · [0.0.22](scalar-annotations.md) | Locate scalar risks in the terminal and GitHub Actions and reduce memory use for detailed JSON reports. | Move a mapping key without changing the baseline, verify large UTF-8 reports and reject late credentials after a session switch. |
| 23 · [0.0.23](scalar-annotations.md#combine-manifests-that-share-a-mapping) | Combine shared scalar annotations, support strict consumer lints and classify transport failures. | Check two dependent clients and one independent client, verify UTF-8 output on Windows and distinguish request timeouts from socket failures. |
| 24 · [0.0.24](http.md#can-i-submit-the-edit-again) | Read HTTP retry delays, defer recovery reads under rate limits and keep unrelated scalar mappings separate. | Test HTTP 429, copied scripts with strict lints and multiple manifests whose mappings share a filename. |
| 25 · [0.0.25](http.md#schedule-one-delayed-read) | Schedule one cancellable read after rate limiting, handle mixed-case response headers and keep a scalar baseline per manifest. | Cancel before dispatch, during authorization and during a request. Catch moved scalar risks even when shared annotations stay unchanged. |
| 26 · [0.0.26](http.md#schedule-one-delayed-read) | Tie recovery reads to the original client, validate nullable time patches and distinguish optional metadata from required public requests. | Switch accounts during authorization and delivery, round-trip every minute of the day and check request counts under throttling and fallback. |
| 27 · [0.0.27](cache.md) | Reuse normalized caches, [share WebSockets](subscriptions.md#share-one-websocket) and [fetch schemas](fetch-schema.md) with environment credentials. | Check normalized updates with graphql and Ferry, cancel individual listeners across shared retries and preserve snapshots on failed refreshes. |
| 28 · [0.0.28](cache.md#match-the-stores-key-policy) | Audit and optionally add cache keys to requests. [Close shared WebSocket sessions](subscriptions.md#end-a-shared-session) on sign-out. | Verify mixed-client cache reads, composite keys, alias conflicts and independent client closure across retries. |
| 1.0 readiness | Close validation gaps, test interoperation with existing Dart clients, document compatibility and stabilize public APIs. | Check supported GraphQL rules against a published corpus, audit breaking changes, rerun client examples and profile representative apps. |

Release each increment after its checks pass. Document features and limitations in the changelog. Test the exact hosted package in a clean consumer project and prioritize the next milestone by observed migration failures.

## Ongoing compatibility checks

Keep the [100 public schema checks](public-apis.md) separate from network-free unit tests.
Use synthetic cases for the quoted enum default seen on Thoth, optional
introspection fields missing from indexers and the JSON media type required
by Genomic Data Commons. Keep strict validation and report the failing
argument when a server supplies a string in place of an enum default.
Use the same snapshots across releases to distinguish a changed schema from
a generator regression. Preserve the original diagnostics for upstream issues.

Verify identity and revision before accepting a recovered write, separate
calendar cache keys by account, and test partial stream recovery with independently
decoded but equal snapshots. Measure equality and hashing on large nested lists.

## Further integration work

Evaluate persisted documents, shared sockets and HTTP/2 or HTTP/3 adapters. Compare cold generation with one-file rebuilds. Verify protocol negotiation, backpressure and cancellation on each platform before claiming support.

## Architecture

1. Parse GraphQL SDL and operations with the Dart gql parser. Preserve source locations in diagnostics.
2. Build indexes for named types, fields and operation roots. Validate variable usage, literal inputs and selections before emitting source.
3. Build operation-specific models with response keys, GraphQL nullability and reachable input types. Keep defaulted parameters distinguishable from required ones.
4. Emit one deterministic Dart library. Keep the command line, compiler and runtime in separate libraries so the runtime import stays usable in a browser.
5. Send the original operation semantics through an injectable transport. Decode data separately from GraphQL errors and protocol failures.

The [upstream review](upstream.md) explains the edge cases behind these checks. The [discovery plan](discovery.md) covers packaging and search visibility.
