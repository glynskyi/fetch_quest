# GraphQL validation coverage

Fetch Quest checks a local schema and named documents before generating Dart.
This matrix describes the [September 2025 GraphQL specification](https://spec.graphql.org/September2025/)
rules exercised by this client compiler. The test links identify representative
controls and failures. A passing schema, generation count or public query
cannot establish full specification coverage.

## Type system

| Rule group | Coverage | Checks and controls |
| --- | --- | --- |
| [Schema and root types](https://spec.graphql.org/September2025/#sec-Schema) | Supported | Explicit and conventional roots, unique object roots, missing query root, duplicate definitions and extension conflicts. [Schema extensions](../test/schema_extensions_test.dart), [validation](../test/validation_test.dart) |
| [Object types](https://spec.graphql.org/September2025/#sec-Objects) and [interfaces](https://spec.graphql.org/September2025/#sec-Interfaces) | Supported with an opt-in relaxation | Check field names, result subtyping, inherited arguments, additional required arguments, interface cycles and reserved names. An implementation-only deprecation requires `allow_deprecated_implementations: true`. [Contracts](../test/schema_conformance_test.dart), [covariance](../test/schema_extensions_test.dart) |
| [Unions](https://spec.graphql.org/September2025/#sec-Unions) and [enums](https://spec.graphql.org/September2025/#sec-Enums) | Supported | Unique nonempty member lists, object membership, reserved enum values, aliases in exclusive branches and enum defaults. [Extensions](../test/schema_extensions_test.dart), [projection](../test/polymorphism_test.dart), [defaults](../test/enum_defaults_test.dart) |
| [Input objects](https://spec.graphql.org/September2025/#sec-Input-Objects) | Supported | Input types, non-null cycles, default expansion cycles, null and empty-list termination. [Extensions](../test/schema_extensions_test.dart), [compiler cases](../test/compiler_edge_cases_test.dart) |
| [OneOf inputs](https://spec.graphql.org/September2025/#sec-OneOf-Input-Objects) | Supported | Nullable fields, no defaults, exactly one non-null selection, non-null variables in a direct choice, extension constraints. [OneOf](../test/one_of_test.dart) |
| [Directives](https://spec.graphql.org/September2025/#sec-Type-System.Directives) | Supported for declared custom directives | Validate declarations and applications, including forward references, input coercion, repeatability, cycles through types or directives and all eleven SDL locations. [Schema directives](../test/schema_directives_test.dart), [built-ins](../test/schema_conformance_test.dart) |
| [Scalars](https://spec.graphql.org/September2025/#sec-Scalars) | Partial | Check built-in literal kinds, finite floats and signed 32-bit integers. Custom scalar semantics belong to the server and the selected codec. [Numbers](../test/numeric_test.dart), [custom codecs](../test/scalar_test.dart) |
| [Introspection](https://spec.graphql.org/September2025/#sec-Introspection) | Partial | Import a saved introspection result and validate the reconstructed SDL. If an SDL export redeclares built-in types such as `__Schema` or references `__TypeKind`, export the application schema alone or supply introspection JSON in a `.json` file. Omitted metadata can produce warnings. Introspection cannot reconstruct arbitrary directive applications. [Snapshot import](../test/introspection_test.dart) |

## Executable documents

| Rule group | Coverage | Checks and controls |
| --- | --- | --- |
| [Operations](https://spec.graphql.org/September2025/#sec-Validation.Operations) | Partial | Require named operations, unique names, executable definitions and known roots. Reject even a lone anonymous operation for generation. [Validation](../test/validation_test.dart) |
| [Subscriptions](https://spec.graphql.org/September2025/#sec-Single-Root-Field) | Supported | A single non-introspection root response key after grouping. Check fragments, repeated selections and conditional roots. [Root collection](../test/operation_conformance_test.dart) |
| [Fields](https://spec.graphql.org/September2025/#sec-Validation.Fields) | Supported for application fields | Check parent scope, leaf and composite selections, aliases, arguments, possible types and nested merge conflicts. Support `__typename`. Use the schema downloader for server introspection. [Merge rules](../test/operation_conformance_test.dart), [validation](../test/validation_test.dart) |
| [Arguments](https://spec.graphql.org/September2025/#sec-Validation.Arguments) and [values](https://spec.graphql.org/September2025/#sec-Values) | Partial | Check missing, unknown or repeated arguments and input fields, list coercion, nullability, scalar kinds and enum membership. Use variables for structured custom scalar values in executable documents. [Validation](../test/validation_test.dart), [OneOf](../test/one_of_test.dart) |
| [Fragments](https://spec.graphql.org/September2025/#sec-Validation.Fragments) | Supported within compiler limits | Validate definitions, spreads, recursion, unused fragments and type overlap. Repeated and disjoint branches retain their own selection rules. [Fragments](../test/validation_test.dart), [edge cases](../test/compiler_edge_cases_test.dart) |
| [Directives](https://spec.graphql.org/September2025/#sec-Directives-Are-Defined) | Partial | Check all eight executable locations, repetition, declared arguments and conditional selections. The runtime cannot consume incremental responses using `@defer` or `@stream`. [Executable directives](../test/directives_test.dart), [conditions](../test/operation_conformance_test.dart) |
| [Variables](https://spec.graphql.org/September2025/#sec-Validation.Variables) | Supported | Unique names, input types, defined and used variables, variable locations, defaults, required list items and OneOf choices. [Validation](../test/validation_test.dart), [edge cases](../test/compiler_edge_cases_test.dart), [OneOf](../test/one_of_test.dart) |

## Generation limits and unsupported features

| Input | Compiler behavior | Verified alternative |
| --- | --- | --- |
| A single [anonymous operation](https://spec.graphql.org/September2025/#sec-Lone-Anonymous-Operation) | GraphQL permits it. Fetch Quest requires a name for the Dart operation class. | [Name the query](../test/validation_test.dart). |
| [Introspection](https://spec.graphql.org/September2025/#sec-Introspection) in user operations | Generate `__typename`. Reject `__schema` and `__type` as [unknown application fields](../test/schema_conformance_test.dart). | [Download a schema](../test/fetch_schema_cli_test.dart) separately. |
| A structured literal for a custom scalar in an operation | Even when a server accepts the literal, the compiler cannot infer the types of its nested variables. | [Pass one variable for the scalar](../test/schema_directives_test.dart). |
| Incremental delivery | Reject [`@defer` and `@stream`](../test/directives_test.dart) even if the server declares them. | Request a complete result for each query. |
| Federation imports | Reject undeclared annotations. Reading `@link` arguments does not import definitions from another schema. | Supply [complete local definitions](../test/schema_directives_test.dart) or a composed client schema. |

## Schema annotation example

An annotation may appear before its definition. A type and its extensions
share one directive location. The same non-repeatable annotation on two
separate fields is legal.

```graphql
type Query { book: Book }
type Book @owner(team: LIBRARY) { title: String }
extend type Book { edition: Int }
directive @owner(team: Team!) on OBJECT
enum Team { LIBRARY }
```

Adding `@owner` to the extension would duplicate a non-repeatable directive.
Moving it to `title` would fail the location check. Replacing `LIBRARY` with
`"LIBRARY"` would supply a string where an enum member is required.

Earlier versions ignored undeclared annotations in SDL. Supply complete
directive definitions, including argument types, when importing partial
server SDL. For a federated API, prefer the composed client schema. Fetch
Quest does not fetch definitions from a federation link, execute resolvers,
or implement a server's custom directive logic. A structured constant in an
SDL custom scalar slot can represent server-defined data. Duplicate nested
keys are rejected. Validate the scalar's actual semantics on the server.

## Scope of the checks

Both `validate` and `generate` run schema and operation checks. Generation
also emits a Dart library. Verify the library with `dart analyze` and compile a
caller. A freshness check alone cannot catch invalid Dart or incompatible
application assumptions.

This compiler uses the Dart gql parser and enforces nesting and expansion
budgets. Its tests cover [string decoding](../test/string_literals_test.dart)
and [selection limits](../test/operation_conformance_test.dart). Exhaustive
lexer conformance, server execution, authorization and response delivery are
outside this matrix.
