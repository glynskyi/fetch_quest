# Fetch Quest 0.0.2 plan

## Goal

Move a Flutter app from a collection of plain queries and mutations toward a complete operation library. Keep the 0.0.1 API usable. Measure adoption by generating, analyzing and executing representative documents. Count concrete capabilities and failing fixtures instead of estimating a percentage of the GraphQL specification.

## Work and release checks

1. Reproduce the published baseline in a separate consumer workspace. Record dependency resolution, validation and generation separately. Confirm the lockfile uses the exact hosted package.
2. Build the schema index before validating operations. Merge supported SDL extensions, resolve interface implementors and union members, and reject invalid contracts and impossible fragment spreads.
3. Validate field selections in their declared GraphQL scopes. Collect selections per concrete type and generate sealed Dart variants. Preserve aliases, conditional fields, variable defaults and independent list nullability. Test the serialized document and decoded data together.
4. Support typed custom scalars in both directions. Exercise nullable values, lists, inputs, nested results and invalid configuration. Keep JSON-compatible objects as the default for unmapped scalars.
5. Give subscriptions a typed stream API with a replaceable transport. Test setup, GraphQL errors, cancellation and server completion independently of HTTP request execution.
6. Verify reproducible generation, actual Dart compilation, browser compatibility, benchmarks, CLI diagnostics and the pub.dev preflight. Compare against the same migration corpus. Publish only a reviewed, tagged revision after the checks pass.
7. For every published version, send an independent agent to a clean consumer workspace. Test the hosted artifact and nominate the next fixes by migration impact. Keep consumer sources and identifying details private.

## Subsequent work

Evaluate incremental generation, normalized cache interoperability and native HTTP/2 or HTTP/3 adapters separately. Require a real server negotiation test before documenting support for a particular protocol.
