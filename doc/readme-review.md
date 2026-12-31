# What the Fetch Quest README should prove

> Historical review of 0.0.31. See [the 1.0 changes and compatibility policy](compatibility.md) for current behavior.

Review of the [0.0.31 README](https://github.com/glynskyi/fetch_quest/blob/v0.0.31/README.md)
on 31 December 2026, ahead of 1.0.

**Lead with a check that a team can run before it decides to switch.**
A developer with an existing Flutter app should be able to catch a missing
GraphQL argument, locate it in the source, fix it and keep the current client.
Then show the same operation as a typed Dart call. This gives a new user a
first query and an existing team a low-risk way to evaluate a migration.

## What gets in the way today

The published page has 610 lines and 21 second-level headings. It opens
well. The GraphQL alias `label: title` becomes `book.label` in Dart, and the
reader can see both sides at once. Then the page asks them to choose among
seven feature descriptions and three examples that assume a checkout.
The first install command is on line 76. The first runnable `validate`
command is on line 151. A reader who follows the first shell block in
their own project is missing the repository's `example/example.dart`.

| Priority | Editorial change | What the reader can verify |
| --- | --- | --- |
| First | Offer two paths near the top. Use a dev dependency for validation alone and a runtime dependency for imported generated code. Put the Flutter and Dart minimums beside them. | A developer can choose a command that fits their app before cloning anything. |
| First | Use a single Books schema and query through failure, fix, generation and a local result. Point out one field absent from the model. | A misspelled field or missing argument fails. The fix yields a typed alias with no API account. |
| First | Show the migration and comparison links next to the first result. Include the tested package versions and an example where a competing tool fits better. | A team can check one operation and keep its existing widgets, cache and remaining callers. |
| Next | Give the CLI and builder one shared manifest example. Link to longer setup, CI and troubleshooting guides. | Both paths agree on the generated file. A stale file fails a read-only check. |
| Next | Move the GitHub and AniList tours after the local path. Label checkout, authentication and network requirements separately. | The reader knows why the GitHub example needs a login and the AniList demo does not. |
| Next | Put a short limits section beside the decision to adopt. Keep detailed protocol and scalar rules in the guides. | Someone using anonymous operations, incremental delivery or a reactive store can identify extra work before replacing a client. |

## What changed in the draft

The [revised README](../README.md) puts installation and validation in its first shell block. A new developer can reproduce a failure, fix the query, run the decoded response offline and then choose a client or a watcher. The [recipes](recipes.md) retain detailed examples, protocol limits and the support matrix. Earlier links into the main README from the repository still have matching headings.

The [onboarding test](../tool/check_onboarding.dart) exercised both SDK targets, Flutter 3.50.0 and 3.50.4, using temporary consumers with local package overrides. It ran the missing-ID example, checked the exact diagnostic, generated the Books client, analyzed the HTTP snippet and printed the expected offline result. A valid query edit left validation green but failed both freshness checks. Neither check changed the output. The [agent guide](agent-setup.md) includes first-install, watch and migration prompts.

### Search and discoverability

On 31 December 2026 both [Fetch Quest](https://pub.dev/packages/fetch_quest/score) and the [builder](https://pub.dev/packages/fetch_quest_builder/score) had 160/160 points. Keep the existing package metadata. The main opportunity is what a visitor can accomplish after arriving.

| Search on pub.dev | Observed rank | Model with revised README |
| --- | ---: | ---: |
| [graphql code generator](https://pub.dev/packages?q=graphql+code+generator) | 1 | 1 |
| [graphql validation](https://pub.dev/packages?q=graphql+validation) | 1 | 1 |
| [graphql codegen](https://pub.dev/packages?q=graphql+codegen) | 3 | 2–3 |
| [graphql client](https://pub.dev/packages?q=graphql+client) | 8 | 6–9 |
| [graphql subscription](https://pub.dev/packages?q=graphql+subscription) | 4 | 3–5 |
| [graphql cache](https://pub.dev/packages?q=graphql+cache) | 20 | Outside the first 19 |
| [graphql build_runner](https://pub.dev/packages?q=graphql+build_runner) | 1 | 1 |

A local model compared the first 20 results for 24 searches, matching 97–100% of observed pairwise ordering with the current text. The ranges show sensitivity to a small score change. These estimates apply to the unpublished draft. Actual positions may change after indexing. The current text already matched all primary query terms through the description or topics. In the first revision the singular “subscription” dropped out of the indexed introduction. Restoring it in a sentence about streaming brought that search back into the model.

Two alternative descriptions mentioned cache adapters. Both moved “graphql cache” toward first place in the model but pushed “graphql generate” from second to an estimated 10–17 and “graphql stream” from first to 3–4. One also lost ground for “graphql models” and “graphql builder”. Keep the core positioning and recheck all queries after the next release. Search positions tell us where the package appears. Correctness and adoption need separate tests.

## What comparable packages teach

The table compares published documentation and supported workflows. Versions
come from pub.dev's stable releases on the review date. The observations use
the README in each version's archive, including the 30 December Ferry releases.
The separate experiments below identify what we actually ran.

| Package and reader need | What the package shows well | What Fetch Quest should do |
| --- | --- | --- |
| [graphql_codegen 3.0.2](https://pub.dev/packages/graphql_codegen/versions/3.0.2) · generate alongside an existing client | The first install command appears on line 24 of 905. It separates build dependencies from optional clients and follows a field alias into generated code. | Keep that short path. Show how to validate the same operation independently and [run both generators](migration.md#run-both-generators-in-one-build) before switching call sites. |
| [flutter_graphql_codegen 3.4.0](https://pub.dev/packages/flutter_graphql_codegen/versions/3.4.0) · preserve an existing Flutter UI | The opening pairs a query with its Dart call and directs Artemis and graphql_codegen users to a configuration migration command. It offers generated widgets and hooks. | Make the agent-assisted migration easy to find. Identify settings requiring a human decision, especially scalar conversion and generated widget replacements. Teams that need generated hooks have a reason to keep their current stack. |
| [Gqlify 0.1.0](https://pub.dev/packages/gqlify/versions/0.1.0) · simplify a call site | A before-and-after Dart example makes the new API easy to judge. Its documentation includes server and command-line use. | Show an equivalent read with the same variables, nullability and error handling. Fetch Quest 0.0.31 requires Flutter for dependency resolution even when the generated Dart has no widgets. |
| [Ferry 0.17.0](https://pub.dev/packages/ferry/versions/0.17.0) and [ferry_generator 0.14.0](https://pub.dev/packages/ferry_generator/versions/0.14.0) · keep cached UI in sync | A short overview directs readers to [store configuration](https://ferrygraphql.com/docs/setup/) and [generated request types](https://ferrygraphql.com/docs/codegen/). Optimistic updates and pagination matter to this audience. | Explain which component owns cache and refresh behavior. Show one explicit read through a shared store, then the case where another reader misses. Preserve the app's optimistic update and pagination logic during a trial. |
| [graphql 5.2.4](https://pub.dev/packages/graphql/versions/5.2.4) and [graphql_flutter 5.3.0](https://pub.dev/packages/graphql_flutter/versions/5.3.0) · compose networking and widgets | The Flutter page focuses on provider, widget and hook usage. The Dart page covers links, observable queries, cache policies and uploads. | Separate the transport and UI decisions. A signal-triggered `watchQuery` refetch needs a trigger. Writing to a shared store alone does not establish a reactive UI subscription. |
| [ferry_generator2 0.1.0](https://pub.dev/packages/ferry_generator2/versions/0.1.0) and [gql_build 0.14.0](https://pub.dev/packages/gql_build/versions/0.14.0) · model optional inputs | Both document tri-state inputs. Ferry Generator 2 also documents sealed variants and optional helpers such as `copyWith`. | Demonstrate a concrete patch. Compare the wire value of an omitted field with an explicit null, then [guard a nullable encoder](scalars.md#prevent-accidental-clears). Fetch Quest does not generate `copyWith`. |
| [GraphLink 6.1.1](https://pub.dev/packages/graphlink/versions/6.1.1) · generate across platforms | Its CLI and page cover multiple target languages, client and server generation, upload support and persisted requests. | Be specific about the Dart and Flutter workflow. Show the selected response shape, shared CLI and builder settings, and CI feedback. A standalone CLI by itself is common ground. |

Source line numbers count blank lines and code fences. To repeat the count
for a peer, extract `README.md` from its versioned pub.dev archive. For example,
`curl -fsSL https://pub.dev/api/archives/graphql_codegen-3.0.2.tar.gz | tar -xzOf - README.md | nl -ba`.
Line counts locate a command in the source. They say little about how long
it takes someone to finish a task.

## Evidence worth putting near the top

### One invalid operation and its fix

Link the [paired validation comparison](validation-comparison.md) and its
[reproduction script](../tool/compare_validation.py). Show both valid controls
and invalid inputs. Separate a diagnostic that identifies the offending
field from a failed build or a generated library that fails analysis. Keep
the exact versions, configuration and limitations beside any headline number.

### Two generators in one app

From the repository root, run `flutter pub get` and
`dart run tool/check_coexistence.dart`. The [test](../tool/check_coexistence.dart)
puts both builders in one project with graphql_codegen 3.0.2 and
build_runner 2.16.2+1. It compares a query response and the mutation variables
for an omitted field and an explicit null. Two examples of the `patch`
object from that test make the result easy to judge.

| Intent | Expected JSON from both generators |
| --- | --- |
| Publish, keeping the subtitle and tags | `{"status":"PUBLISHED"}` |
| Publish, clear the subtitle and empty the tag list | `{"status":"PUBLISHED","subtitle":null,"tags":[]}` |

A team can keep the old generated library while testing a replacement on
these documents. It still needs to compare auth, error policies and cache
behavior on its own client.

### Two real cache stores

On 31 December 2026, a fresh project resolved **hosted Fetch Quest 0.0.31**,
[graphql 5.2.4](https://pub.dev/packages/graphql/versions/5.2.4),
[ferry_cache 0.10.2](https://pub.dev/packages/ferry_cache/versions/0.10.2)
and [ferry_exec 0.8.0](https://pub.dev/packages/ferry_exec/versions/0.8.0).
On Flutter 3.50.4 with Dart 3.14.4 on macOS arm64, six generated libraries
passed analysis with fatal infos. All 14 [tests](../tool/cache_interop/cache_test.dart.in)
passed, seven per store. The tests use synthetic responses and the store
implementations. They do not run the Ferry client or render Flutter widgets.

One passing test is particularly instructive. A result containing only one
union member's ID can satisfy the new reader while a reader asking for both
IDs still misses. [Refreshing the data and updating both readers and writers](cache.md#check-what-each-union-reader-needs)
is a better demonstration of the rollout than a generic cache support badge.

To reproduce, use a temporary checkout of `v0.0.31`. The original
[cache check](https://github.com/glynskyi/fetch_quest/blob/v0.0.31/tool/check_cache.dart)
uses a path dependency and the previous Ferry pair. Replace the three
dependency entries in its embedded pubspec with the following lines, leaving
the `graphql` pin and fixtures unchanged. Then run `flutter pub get` and
`dart run tool/check_cache.dart` in that checkout.

```yaml
  fetch_quest: 0.0.31
  ferry_cache: 0.10.2
  ferry_exec: 0.8.0
```

### Claims that need more evidence

The [public API study](public-apis.md#0018-live-results) reports 102 reads
across 100 schemas on 0.0.18. Two schemas needed adjustments. Label this a
dated interoperability exercise. A successful read says nothing about
unexercised fields or the percentage of the GraphQL specification implemented.

The [benchmarks](../benchmark/README.md) separate in-memory validation,
generation and decoding. A speed comparison would additionally need matching
workloads, equivalent generated behavior, pinned tools, cold and incremental
runs, data on startup and I/O, and repeated measurements on the same host.
Publish the distributions and cases where another tool wins before making
a performance claim. Package scores and search positions measure different
things again.

## Acceptance checks for the 1.0 README

1. **Start from an empty consumer.** Exercise the published snippets using
   the minimum and stable SDKs. Validate the broken example, check its reported
   file and location, fix it, generate the library, analyze it and compare the
   local result to the displayed output. Avoid relying on files from this repo.
2. **Try the alternative path.** Resolve the documented builder pair and run
   the same manifest through both workflows. Check both stale-file failures
   and confirm the checks preserve the previous output.
3. **Migrate and roll back one operation.** Try the instructions with
   graphql_codegen and with an existing cache consumer. Compare the request,
   typed result, partial errors and variable omissions. Send writes through
   only one client. Revert the caller and verify the original screen still works.
4. **Check both publication surfaces.** Follow internal and incoming links
   on GitHub and pub.dev, including old heading anchors. Verify the default
   thumbnail, light and dark rendering, mobile tables and code fences.
   Check the agent installation path against a published tag in both tools.
5. **Observe first use.** Give five developers the same app, SDK and local
   schema. Record how many fix a query unaided within five minutes and run a
   typed read within fifteen. Aim for four of five, record where people stop,
   then repeat with new readers after edits. These are proposed targets.
