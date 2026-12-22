# Fetch Quest discovery on pub.dev

Lead with **GraphQL code generator and typed client for Dart and Flutter**. Make the schema-first workflow visible in the first example. The example should show what developers provide, what Fetch Quest generates, and how the app selects fields and executes a request. Several competitors take a GraphQL schema as input, and GraphLink also markets schema-first client generation.

## Package metadata

Metadata selected for version 0.0.1 reflects the tested workflow.

```yaml
description: >-
  Schema-first GraphQL code generator and typed client for Dart and Flutter.
  Validate operations, generate Dart models and run queries and mutations over HTTP.
topics:
  - graphql
  - codegen
  - graphql-client
  - schema
  - http
```

Dart recommends an English description of 60–180 characters and allows up to five topics. The graphql and codegen topics are already used by published GraphQL tooling. Add the source repository and issue tracker when their URLs are live, and link a documentation site if one exists. [Dart pubspec reference](https://dart.dev/tools/pub/pubspec) · [gql_build listing](https://pub.dev/packages/gql_build)

Use **Fetch Quest** as the README title and open with “Fetch Quest is a schema-first GraphQL code generator and typed client for Dart and Flutter.” Put installation, schema input, the generation command, and a complete typed request before the longer reference material. Use the same runnable example to explain which files change when the schema changes.

## Competitors and substitutes

| Package | Documented workflow | What Fetch Quest should demonstrate |
| --- | --- | --- |
| [graphql_codegen](https://pub.dev/packages/graphql_codegen) | Takes a schema and operation documents through `build_runner`. Generates Dart types, serialization and optional client integrations for `graphql` and `graphql_flutter`. | Port one operation and show changes to source files, generated code and client calls. Explain the approach to fragments, variables and custom scalars where supported. |
| [Ferry](https://pub.dev/packages/ferry) and [ferry_generator](https://pub.dev/packages/ferry_generator) | Typed GraphQL client with generated immutable operation and fragment models, a configurable link layer and typed cache access. | Show the generator/client setup and list the transport and cache behaviors developers can rely on in the current release. |
| [GraphLink](https://pub.dev/packages/graphlink) | Generates typed client and server code from the schema across languages, including Dart. | Show how developers select fields and what the resulting Dart types look like. Explain schema updates and runtime dependencies using the same example. |
| [flutter_graphql_codegen](https://pub.dev/packages/flutter_graphql_codegen) | Reads a schema and operation files through `build_runner`, generates models and extensions for `package:graphql`, and uses `json_serializable`. | Spell out the build commands and runtime dependencies needed to regenerate code from a clean checkout. |
| [gql_build](https://pub.dev/packages/gql_build) | Provides builders for typed GraphQL requests and response data in the GQL ecosystem. | Show the full path from schema to executed request so readers can evaluate the generator and runtime together. |
| [graphql_flutter](https://pub.dev/packages/graphql_flutter) | Runtime client with Flutter widgets and hooks. Its README points readers to `graphql_codegen` for generation. | Explain the integration boundary and show how Flutter code calls the generated client. |
| [Artemis](https://pub.dev/documentation/artemis/latest/) | Discontinued generator that points readers to Ferry and the Dart GraphQL ecosystem. | Include Artemis-specific migration guidance if it adds concrete steps beyond the main quickstart. |

## Launch priorities

1. **Make the quickstart the proof.** Use a small schema and a typed request with variables and a nested field. Include a mutation only if the release supports it. Show the actual generated API and use the exact command verified on a clean checkout.
2. **Document migration from `graphql_codegen`.** Give one equivalent example before and after the migration, the dependencies and config the example needs, and release-specific coverage for fragments, custom scalars, error handling, caching and subscriptions. State any changes required at call sites. Link the guide near the quickstart.
3. **Check package quality.** Run `flutter pub publish --dry-run` when the package is ready and inspect the files and warnings. Review the rendered README, example, API docs, declared SDK/platform support and score report when the listing is available. [Publishing packages](https://dart.dev/tools/pub/publishing) · [Package scoring](https://pub.dev/help/scoring)
4. **Record discovery after release.** Record the release version, date, and position or absence in the first 20 results for each query below. Check weekly for the first month and record the score report, likes and weekly downloads at each check. Downloads measure package activity and cannot attribute installs to a search query. [Package scoring](https://pub.dev/help/scoring)

| Search intent | Queries to track |
| --- | --- |
| Find Fetch Quest | `package:fetch_quest`, `fetch quest` |
| Generate types or a client | `graphql code generator`, `graphql codegen`, `schema first graphql` |
| Choose a runtime client | `graphql client`, `graphql client sdk:flutter` |
| Switch tooling | `graphql_codegen alternative` |
| Browse the category | `topic:graphql topic:codegen` |

Pub.dev weighs matches in the package name, description, README, documentation comments and identifiers, followed by download and like counts and pub points in its published order of importance. Use category language in metadata and substantive sections of the README. A competitor name belongs where the guide describes a migration or comparison. [Pub.dev search help](https://pub.dev/help/search)

Research snapshot, 22 December 2026. Package comparisons come from indexed package pages and documentation. Live pub.dev query results and availability of the `fetch_quest` name could not be verified in this environment. The query list is a measurement plan.
