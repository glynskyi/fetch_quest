# Finding Fetch Quest on pub.dev

## Search baseline for 0.0.9

On 23 December 2026 at 11:15 UTC, [Fetch Quest 0.0.9](https://pub.dev/packages/fetch_quest/versions/0.0.9) had [160/160 pub points and six likes](https://pub.dev/api/packages/fetch_quest/score). These positions compare the same searches in [default order](https://pub.dev/help/search#ranking) before and after the description and README changes. A dash means the package did not match.

| Search | 0.0.8 | 0.0.9 |
| --- | ---: | ---: |
| `graphql http client` | 31 | 5 |
| `graphql stream` | 29 | 2 |
| `graphql transport ws` | — | 8 |
| `graphql type safe` | — | 32 |
| `graphql code generator` | 8 | 5 |
| `graphql codegen` | 15 | 13 |
| `graphql build_runner` | 4 | 3 |
| `graphql validation` | 1 | 1 |
| `graphql watch` | 1 | 1 |

Version 0.0.10 keeps the description and topics. Likes also changed between observations, so the comparison cannot isolate the effect of wording or show how many searches led to installs.

## Search baseline for 0.0.8

On 23 December 2026 at 08:14 UTC, [Fetch Quest 0.0.8](https://pub.dev/packages/fetch_quest/versions/0.0.8) had [160/160 pub points, five likes and zero reported downloads in 30 days](https://pub.dev/api/packages/fetch_quest/score). These are observed positions in [default search order](https://pub.dev/help/search#ranking). A dash means the package did not match.

| Search | 0.0.8 position |
| --- | ---: |
| `graphql` | Below 100 |
| `graphql client` | 39 |
| `graphql flutter` | 38 |
| `graphql codegen` | 15 |
| `graphql schema` | 10 |
| `graphql code generator` | 8 |
| `graphql subscriptions` | 7 |
| `graphql code generation` | 6 |
| `graphql build_runner` | 4 |
| `graphql fragments` | 4 |
| `graphql websocket client` | 3 |
| `graphql validation` | 1 |
| `graphql watch` | 1 |
| `graphql http client` | 31 |
| `graphql stream` | 29 |
| `graphql transport ws` | — |
| `graphql type safe` | — |

Compared with 0.0.7, `graphql validation` moved from 16 to 1 and `graphql code generation` from 21 to 6. The broad term `graphql` already has a full text match. Version 0.0.9 keeps all five topics and names the HTTP client and stream support in the description. The README shows the generated Dart call beside its query and names the WebSocket protocol before the quickstart.

After pub.dev indexes the next release, repeat these searches and record the new score and positions. Check `graphql http client`, `graphql stream` and `graphql transport ws` first. Compare the results again after the download count has had time to update.

## Search baseline for 0.0.7

On 22 December 2026 at 20:10 UTC, [Fetch Quest 0.0.7](https://pub.dev/packages/fetch_quest/versions/0.0.7) had 160/160 pub points and four likes. These positions use the default [pub.dev search order](https://pub.dev/help/search#ranking) before the description and topic changes. A dash means the package did not match.

| Search | Position |
| --- | ---: |
| `graphql watch` | 1 |
| `graphql build_runner` | 4 |
| `graphql code generator` | 8 |
| `graphql schema` | 9 |
| `graphql codegen` | 15 |
| `graphql fragments` | 16 |
| `graphql validation` | 16 |
| `graphql code generation` | 21 |
| `graphql websocket client` | — |
| `graphql subscriptions` | — |

For the next release, keep `graphql`, `codegen` and `gql`. Add `code-generation` and `schema-validation` so developers searching for those tasks can find the package. This gives up the exact `topic:graphql-client` and `topic:schema` filters. The description now mentions WebSocket subscriptions, and the README links to an offline example before the longer setup instructions.

After the release is indexed, compare the same queries and filters. Record the date, version and score with the results. Changes in rankings alone cannot establish which searches led to installs.

## Baseline for 0.0.4

On 22 December 2026 at 01:32 UTC, [pub.dev](https://pub.dev/api/packages/fetch_quest) served **0.0.3**. The [score report](https://pub.dev/api/packages/fetch_quest/score) showed 160/160 points, four likes and no 30-day download figure. Positions use the first two pages in default order. A dash means absent from the first 20.

| Search | 0.0.3 position | First result |
| --- | ---: | --- |
| [package:fetch_quest](https://pub.dev/api/search?q=package%3Afetch_quest) | 1 | fetch_quest |
| [fetch quest](https://pub.dev/api/search?q=fetch%20quest) | 1 | fetch_quest |
| [graphql code generator](https://pub.dev/api/search?q=graphql%20code%20generator) | 8 | graphlink |
| [graphql codegen](https://pub.dev/api/search?q=graphql%20codegen) | 15 | graphql_codegen |
| [graphql client sdk:flutter](https://pub.dev/api/search?q=graphql%20client%20sdk%3Aflutter) | — | ferry |
| [topic:graphql topic:codegen](https://pub.dev/api/search?q=topic%3Agraphql%20topic%3Acodegen) | 14 | gql_build |

The 0.0.4 description kept both “GraphQL code generator” and “codegen without build_runner”. These snapshots cannot explain the ranking changes or measure installs.

Developers migrating from [graphql’s SocketClientConfig](https://pub.dev/documentation/graphql/latest/graphql/SocketClientConfig-class.html) may look for an inactivity timeout and a reconnect delay. Show how a quiet subscription can stay connected while [Dart’s native WebSocket](https://api.dart.dev/dart-io/WebSocket/pingInterval.html) receives pongs. Explain separately when `resetRetriesAfter` restores the retry budget and how to recover missed events after reconnecting.

## Search preview

[Pub.dev uses the first screenshot as its thumbnail](https://dart.dev/tools/pub/pubspec#screenshots). The narrow inspector in 0.0.3 was hard to read at search-result size. Version 0.0.4 showed [the activity chart](activity-union.webp), which was difficult to interpret without the rest of the inspector.

Version 0.0.5 lists the [retriever logo](brand/fetch-quest.webp) first, followed by the chart and [full inspector](inspector.webp) from Framecast. The logo is also in the README. Dart's screenshot guidance asks authors to exclude branding. Check the search result at 100 × 100 and the package sidebar at 190 × 190 after indexing.

## Discovery plan for 0.0.3

On 22 December 2026 at 00:56 UTC, [pub.dev](https://pub.dev/api/packages/fetch_quest) served 0.0.2 with [160/160 points](https://pub.dev/api/packages/fetch_quest/score), zero likes and no 30-day download figure. The six default search positions matched the 00:28 UTC check of 0.0.1. A dash means absent from the first 20 results.

| Search | Position | First result |
| --- | ---: | --- |
| [package:fetch_quest](https://pub.dev/api/search?q=package%3Afetch_quest) | 1 | fetch_quest |
| [fetch quest](https://pub.dev/api/search?q=fetch%20quest) | 1 | fetch_quest |
| [graphql code generator](https://pub.dev/api/search?q=graphql%20code%20generator) | 13 | graphlink |
| [graphql codegen](https://pub.dev/api/search?q=graphql%20codegen) | — | graphql_codegen |
| [graphql client sdk:flutter](https://pub.dev/api/search?q=graphql%20client%20sdk%3Aflutter) | — | ferry |
| [topic:graphql topic:codegen](https://pub.dev/api/search?q=topic%3Agraphql%20topic%3Acodegen) | — | gql_build |

Keep “GraphQL code generator” in the description and explain how to run codegen without build_runner. Keep the five topics stable. Over the next four weekly checks, watch for entry into the top 20 for `graphql codegen` and track whether `graphql code generator` holds position 13 or improves. These observations cannot isolate the effect of a wording change.

Link the [Framecast query inspector](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) beside the first example. Ask readers to search for a title and compare the generated variables before and after. Version 0.0.3 included [one screenshot](https://github.com/glynskyi/fetch_quest/blob/v0.0.3/doc/inspector.png). The larger gallery stays on GitHub.

State the Flutter 3.50.0 minimum near installation. For teams evaluating migration, show how two operations share a named fragment interface, how an unknown enum value retains its wire name, and how native clients authenticate the WebSocket upgrade on reconnect.

## Baseline for 0.0.2

The [package API](https://pub.dev/api/packages/fetch_quest) recorded **0.0.1** on 22 December 2026 at 00:05 UTC. The [score API](https://pub.dev/api/packages/fetch_quest/score) initially returned 0 of 0 points while analysis was pending. At 00:23 UTC it reported 160 of 160 points, zero likes and no 30-day download figure. Record the version with each measurement because these links show the current release.

The [package prefix search](https://pub.dev/api/search?q=package%3Afetch_quest) returned no packages during that check. The first three results for [graphql codegen](https://pub.dev/api/search?q=graphql%20codegen) were graphql_codegen, gql_build and ferry_generator. Fetch Quest was absent from the first ten. Recheck indexing before drawing conclusions about the description.

## Metadata and first example

[Pub.dev search](https://pub.dev/help/search) applies filters first. Text relevance weighs the package name, description, README, then documentation comments and identifiers. Downloads and likes follow, then pub points. The name gives little indication of the category, so make the first sentence useful in isolation.

The 0.0.2 description follows [Dart’s length guidance](https://dart.dev/tools/pub/pubspec#description).

> GraphQL code generator and typed client for Dart and Flutter. Validate operations against a schema and generate models for queries, mutations and subscriptions.

Use [up to five topics](https://dart.dev/tools/pub/pubspec#topics). Keep `graphql`, `codegen`, `graphql-client` and `schema`. Version 0.0.2 replaces `http` with `gql` to join the same filtered results as [gql_build](https://pub.dev/packages/gql_build) and [ferry_generator](https://pub.dev/packages/ferry_generator). Its effect on discovery needs measurement.

Keep the generated constructor and aliased response field above installation. Follow the working example with a missing required argument and the actual CLI diagnostic. Link the [client comparison](migration.md) and show how to regenerate and check generated files in CI.

## What readers will compare

| Alternative | Decision to illustrate |
| --- | --- |
| [graphql_codegen](https://pub.dev/packages/graphql_codegen) generates serializers and client helpers through build_runner. | Use the same SDL and operation to show the direct CLI command, imports and client call. Explain which validation failures prevent generation. |
| [Ferry](https://pub.dev/packages/ferry) offers typed requests and cache access. | Show the HTTP payload and partial errors. State the cache and subscription limits before someone attempts migration. |
| [GraphLink](https://pub.dev/packages/graphlink) generates clients and servers across languages from a schema. | Show why the operation document matters. An alias becomes a Dart field and unselected fields disappear. |
| [sling_gql](https://pub.dev/packages/sling_gql) builds queries from widget field access. | Show the checked-in operation and an executable example that runs without a widget tree. |

## Release checks

1. Inspect the archive with `flutter pub publish --dry-run`. Check the example, license, changelog and public API docs against [pub scoring criteria](https://pub.dev/help/scoring). Review the SDK filters against the platforms actually tested.
2. After analysis, open the rendered [example](https://pub.dev/packages/fetch_quest/example), [API reference](https://pub.dev/documentation/fetch_quest/latest/) and score report. Record version and UTC time alongside points, likes and the 30-day download count.
3. At release and weekly for four weeks, record the position or absence in the first 20 results for `package:fetch_quest`, `fetch quest`, `graphql codegen`, `graphql code generator`, `graphql client sdk:flutter` and `topic:graphql topic:codegen`. Keep the same filters and sort. Downloads alone cannot identify the query that led to an install.
