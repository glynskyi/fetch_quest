# 400 public GraphQL schema files

These checks add 400 public SDL files to the [100 schemas collected from public APIs](public-apis.md). Each file comes from a different GitHub owner. The [registry](https://github.com/glynskyi/fetch_quest/blob/main/tool/more_schemas/cases.json) gives the source file at an exact commit, its SHA-256, its structural fingerprint and the query used. The repository stores neither the upstream schemas nor any API responses.

On 2 January 2027, [Fetch Quest 1.0.4](https://pub.dev/packages/fetch_quest/versions/1.0.4) on Flutter 3.50.4 and Dart 3.14.4 generated **800 libraries** from the 400 files. All passed analysis. All **1,600 typed reads** matched the reference responses, and GraphQL.js validated every outgoing query against its schema.

## Reproduce the checks

Use a Fetch Quest checkout with Flutter, its bundled Dart SDK, Bash, curl, Node.js 18+ and npm on the path. From the repository root, run the following commands. The first run downloads missing source files, checks their hashes and resolves dependencies. The second uses the same files and local package caches.

```sh
cache=$(mktemp -d)
bash tool/more_schemas/run.sh --download "$cache"
bash tool/more_schemas/run.sh --offline "$cache"
```

To compare with a published version, add `--hosted` and the exact version. The runner checks the source, version and package location against pub.dev. Each run prints the temporary consumer directory and leaves it available for inspection. Look there for `pubspec.lock`, `fixtures.json`, the generated Dart libraries under `lib/` and the captured GraphQL documents in `wire.json`.

```sh
bash tool/more_schemas/run.sh --download "$cache" --hosted 1.0.4
```

### Check operation comparisons

For core 1.0.4 or later, set `consumer` to the workspace printed by the
runner. This command uses that workspace's dependencies. It compares each
project with a copy that differs only by a comment, then renames one
conditional field in the shared fragment in memory. All 400 unchanged
projects passed and all 400 edited projects reported the old response key.

```sh
dart --packages="$consumer/.dart_tool/package_config.json" tool/check_comparisons.dart "$consumer"
```

Run the same command with the [public API runner](public-apis.md#reproduce-the-checks)
workspace to check the original documents and introspection snapshots. This
second check leaves their aliases intact. Neither comparison calls a server.

## What one run checks

1. GraphQL.js 16.15.0 validates each full schema and its read query. A local resolver produces two responses with `@include` turned off and on. Each query uses aliases, a named fragment and `__typename`. Of the 400 queries, 368 traverse a list, 306 traverse a second object field and 161 conditionally select an enum.
2. Fetch Quest validates the sources and generates Dart twice under each of `reject` and `preserve`. The repeated generations must match byte for byte. The runner checks formatting and runs `dart analyze --fatal-infos`.
3. A typed Dart caller executes each operation twice through a mock transport. It checks the operation name, variables and selected values, including the omitted field and model equality after a second decode. GraphQL.js parses the outgoing documents, compares them with the original queries and validates them against the schemas.

## How we chose the 300 additions

We kept the [original 100 files](https://github.com/glynskyi/fetch_quest/blob/v1.0.0/tool/more_schemas/cases.json). The search pool included those files and earlier candidates, plus new GitHub code search results for `schema.graphql` containing `type Query`. We excluded forks and looked for object fields that accept a read without required arguments.

| Selection step | Files remaining |
| --- | ---: |
| Public source files screened | 693 |
| GraphQL.js built a valid schema and validated a suitable probe | 562 |
| Fetch Quest generated Dart with its default settings | 541 |
| Selected for repeatable checks, including the original 100 | 400 |

Of the 21 files that failed generation, 11 deprecated an implementation of an active interface field. All 11 generated successfully on a separate retry with [`allowDeprecatedImplementations: true`](recipes.md#validation-and-generation). Six other files involved introspection types and four had invalid defaults or input values.

We kept the default settings for selection. We preferred a mix of query paths and field types and excluded repeated owners, files and schema structures.

## Earlier results on 31 December 2026

These runs used the original 100 SDL files. Use the [v1.0.0 runner](https://github.com/glynskyi/fetch_quest/tree/v1.0.0/tool/more_schemas) to reproduce them.

| Core | Flutter / Dart | Schemas | Generated libraries | Typed reads | Wire documents |
| --- | --- | ---: | ---: | ---: | ---: |
| 1.0.0 working tree | 3.50.0 / 3.14.0 | 100 | 200 | 400 | 100 |
| 1.0.0 working tree | 3.50.4 / 3.14.4 | 100 | 200 | 400 | 100 |
| 1.0.0 hosted | 3.50.4 / 3.14.4 | 100 | 200 | 400 | 100 |
| 0.0.31 hosted control | 3.50.4 / 3.14.4 | 100 | 200 | 400 | 100 |

The 1.0.0 runs produced byte-identical libraries across SDKs. The generated Dart changed for 198 of the 200 libraries compared with 0.0.31. All 100 outgoing documents were identical. In a separate upgrade check, the 0.0.31 libraries ran against the local 1.0.0 runtime without regeneration and passed all 400 reads on each SDK.

## How to interpret the sample

The sources are public project and client schemas found through GitHub code search. We chose self-contained schemas with a query that can retrieve an object without required arguments, and exercised one path per schema. The results count this fixed sample, so they cannot estimate success across arbitrary schemas. Custom scalar values are synthetic. The suite does not contact the projects' GraphQL services or establish whether they allow anonymous requests.

The [fingerprint](https://github.com/glynskyi/fetch_quest/blob/main/tool/public_apis/fingerprint.cjs) sorts schema definitions and ignores descriptions and deprecation messages. The runner compares each shape with the [recorded shapes](https://github.com/glynskyi/fetch_quest/blob/main/tool/more_schemas/original.json) of the first 100 APIs. One API changed shape between captures and still counts once. Comparing the 400 files against the 1.0.4 replay cache yielded 500 distinct shapes.

To compare a fresh cache of the original `.intro` files, set `consumer` to the directory printed by a run and `original_cache` to that cache.

```sh
NODE_PATH="$consumer/node_modules" node tool/more_schemas/compare_original.cjs "$original_cache"
```

Separately, a live read against the [EHRI portal](https://portal.ehri-project.eu/api/graphql) returned HTTP 200 and decoded a country name and identifier with the generated client. This check is outside the count. The other five endpoints sampled for live discovery did not return usable introspection responses.
