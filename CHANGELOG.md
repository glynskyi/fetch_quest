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
