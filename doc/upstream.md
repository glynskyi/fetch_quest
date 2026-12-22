# GraphQL regression fixtures

These are test cases for Fetch Quest inspired by public reports. The reports describe particular versions or user requests. They do not establish current behavior in another package. Use original, minimal inputs and the linked specification rules to decide expected results.

## First checks for 0.0.2

| Report | Fixture and assertion |
| --- | --- |
| [graphql_codegen #408](https://github.com/heftapp/graphql_codegen/issues/408) describes missing required arguments passing generation. [#340](https://github.com/heftapp/graphql_codegen/issues/340) reports an incompatible fragment. | Start with a valid query for a book by ID. Remove the required ID, then separately spread an author fragment on a book. Require a diagnostic pointing to the operation, a failed CLI exit and unchanged previous output. Include a valid spread on Book. [Required arguments](https://spec.graphql.org/September2025/#sec-Required-Arguments) and [possible spreads](https://spec.graphql.org/September2025/#sec-Fragment-Spread-Is-Possible) |
| [Ferry #605](https://github.com/gql-dart/ferry/issues/605) asks to avoid sending unrelated operations. | Put two queries, a shared fragment and a private fragment in one file. Capture each POST. Parse its query and assert one operation with the matching name and exactly its reachable fragment definitions. Check variables separately. This payload limit is a product choice. |
| [graphql_codegen #339](https://github.com/heftapp/graphql_codegen/issues/339) discusses explicit null, [#338](https://github.com/heftapp/graphql_codegen/issues/338) covers defaults and [Ferry #131](https://github.com/gql-dart/ferry/issues/131) describes an optional list turning into an empty list. | For a nested patch with `tags: [String!]`, assert omission, null, an empty array and a populated array in the decoded request body. For `limit: Int! = 10`, allow omission, reject null and preserve zero. Repeat at variable level. [Input coercion](https://spec.graphql.org/September2025/#sec-Input-Objects) and [variable coercion](https://spec.graphql.org/September2025/#sec-Coercing-Variable-Values) |
| [Apollo Kotlin #6849](https://github.com/apollographql/apollo-kotlin/issues/6849) reports an order dependency in error-aware parsing. | Return the same partial result twice, swapping the order of data and errors in the JSON text. Assert the same typed data, nullable failed field, extensions and error path with an alias and a list index. [Response positions](https://spec.graphql.org/September2025/#sec-Response-Position) |

## Scaling and generated code

- [Apollo Kotlin #6938](https://github.com/apollographql/apollo-kotlin/issues/6938) reports a compiler slowdown during field merging. Build a diamond where two fragments spread a common leaf. Repeat across several depths. Track validation time separately from emission and count emitted definitions. Add one conflicting alias in the second branch to catch overly broad caching. A back edge must fail with a [fragment cycle](https://spec.graphql.org/September2025/#sec-Fragment-Spreads-Must-Not-Form-Cycles).
- [Ferry #654](https://github.com/gql-dart/ferry/issues/654) reports uncompilable generated scalar assignments with type overrides. When adding scalar mappings, compile and run a generated consumer using a date scalar as a required argument, optional nested input and nullable list element. Verify the exact JSON value as well as the decoded Dart value.

## Keeping fixtures useful

Pair SDL and operation text with a small expected diagnostic or JSON request and response. Use a valid neighboring case for each rejected document. For accepted documents, run the generated Dart through the public client with a mock HTTP transport. Inspect parsed operations and JSON keys so whitespace changes do not break wire tests.

[Apollo Kotlin’s data builders](https://www.apollographql.com/docs/kotlin/testing/data-builders) illustrate deriving test data from selections. Keep at least one independently authored JSON response for aliases, nullability and errors so the generator and test data cannot silently share the same mistake.
