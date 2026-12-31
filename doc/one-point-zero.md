# What must be true before Fetch Quest 1.0?

> Historical review of 0.0.31. See [the 1.0 changes and compatibility policy](compatibility.md) for current behavior.

31 December 2026 · Review of [core 0.0.31](https://pub.dev/packages/fetch_quest/versions/0.0.31) with [builder 0.0.25](https://pub.dev/packages/fetch_quest_builder/versions/0.0.25)

**Decision — stay in preview.** A team can already add a useful GraphQL validation check without replacing a working client. The next promise to earn is that a valid operation produces usable Dart, and that data read from a cache is as trustworthy as data read from the network. Two reproduced failures currently break that promise.

[Technical findings](stability-review.md) · [Comparison with graphql_codegen](validation-comparison.md) · [README review](readme-review.md) · [Agent setup](agent-setup.md) · [Longer-term roadmap](roadmap.md)

## Where Fetch Quest earns a place

| Situation | Recommendation | Evidence and limit |
| --- | --- | --- |
| An existing app wants earlier feedback | Add `validate` as a development-only CI step first. | In a [16-document exercise](validation-comparison.md), generation stopped on 10/10 invalid cases versus 2/10 with graphql_codegen. The latter produced usable Dart for one more valid control. The corpus was selected by maintainers. |
| A small team needs a typed client | Use the CLI for one schema and one generated library. Add the builder when a watch process pays for itself. | The [onboarding checks](../tool/check_onboarding.dart) run the same inputs through both paths and catch stale output. No extra build step is needed to validate. Flutter is still required to resolve the package. |
| A team wants to leave graphql_codegen | Switch variables and decoding for one query while preserving its repository contract, client and document. Compare the wire body and revert the caller once. | [Two generators can coexist](migration.md#run-both-generators-in-one-build). Existing hooks, widget behavior and application error policy need explicit handling. |
| An app relies on normalized cache updates | Keep its store. Verify cache reads and UI notifications separately before changing traffic. | [Fourteen store tests](readme-review.md#two-real-cache-stores) passed. Two reads can both succeed while hitting the network twice. A reader expecting another ID can still miss after all policy checks pass. |
| An app depends on reactive queries, optimistic state or offline queues | Retain those parts of the existing client until the app demonstrates equivalent behavior. | [Event-driven refresh](recipes.md#refresh-a-query-on-events) fetches again on a signal. It does not subscribe to arbitrary cache writes. |
| A team wants incremental delivery or a Dart-only server | Wait or choose a workflow that currently supports that requirement. | The runtime does not implement `@defer` or `@stream`. The package declares a Flutter SDK floor. |

The most defensible product claim is **a way to check an existing app before migrating it, with a measured advantage on specific validation failures**. A broader speed, reliability or complete replacement claim needs different evidence.

## Order of work

These are proposed milestones. Only the first patch has a suggested version. Ship each change with a small synthetic failure, a passing neighbor and a documented upgrade path. Split a milestone when a behavioral change needs its own review.

### 1. Make valid documents compile — proposed 0.0.32

1. **Reserve `main` in the top-level Dart namespace.** Test an operation, enum and input object named `main`, a field named `main` and a colliding `main2`. Keep document bytes and operation names unchanged. Compile a caller and analyze the output on both workflows. The old freshness checks alone passed the broken file.
2. **Turn those examples into a reusable generator acceptance test.** Check reserved identifiers, aliases, fragment-derived type names, enum preservation and multiple input orders. Compare public declarations separately from request bytes. The [first reproduction](stability-review.md#1-a-valid-operation-can-generate-invalid-dart) is the smallest starting point.
3. **Run onboarding checks in CI.** Keep the new [README and skill checks](../tool/check_onboarding.dart) and [installer tests](../tool/install_skill_test.dart) green. Re-run the hosted comparison when the fix ships. Preserve the historical 0.0.31 table.

**Exit** — all six valid controls produce analyzable Dart and the same ten invalid documents are rejected for the intended reasons. Zero unexpected changes to unrelated public names or request bodies. A naming-only patch can ship independently of the decoder changes.

### 2. Protect data before writing to a cache

- **Distinguish a missing unconditional field from explicit null.** The current decoder accepts both and can cache a malformed response. Require presence for guaranteed selections. Handle aliases, nested objects, lists, nullable parents, abstract variants, conditional spreads, `@skip` and `@include`. Test error paths where null legitimately propagates. Define how a partial store miss differs from a malformed network reply. Review the compatibility impact before changing defaults.
- **Verify actual readers and writers.** Exercise cache-first, network-only refresh and rollback with graphql and Ferry adapters. Report disabled key paths separately from satisfied paths. Give CI a reviewed opt-out list. Distinguish source selections from injected keys. Compare affected operations and persisted hashes before changing either policy.
- **Make missing input, null and invalid encodings observable.** Keep one mutation writer. Test absent, explicit null, zero, false, empty list, invalid calendar values and an encoder returning null. Add a regression combining a nullable scalar guard with a deprecated union key and a partially covered operation.

**Exit** — a malformed network response cannot populate either store as a successful null. Legitimate conditional omissions and explicit nulls decode. A mutation updates the intended readers or produces a documented, tested invalidation and refetch. No lost write response causes a second write. [Reproduction and edge cases](stability-review.md#2-an-absent-nullable-field-looks-like-a-successful-null)

### 3. Freeze the promises a user upgrades against

| Contract | Decide and document | Proof required before a candidate |
| --- | --- | --- |
| GraphQL support | Index supported, partial and unsupported rules against the [September 2025 spec](https://spec.graphql.org/September2025/#sec-Validation). Require at least one valid and one invalid case for each supported rule. | Include the four [custom SDL directive failures](stability-review.md#sdl-validation-has-a-narrower-scope-than-operation-validation). Implement them or state the exact exclusion. Record any intentionally stricter generation rule separately. |
| Generated Dart | Define stability for fixed inputs, naming collisions, fragment interfaces, optional values and unknown enum variants. Decide whether lists can change after hashing. | Compare declarations before and after adding a colliding operation, then reorder files. Exercise map keys, nested arrays, sealed switches, equality and previous consumer code. |
| Runtime | Specify partial errors, thrown exceptions, HTTP status, scalar codecs, ownership of injected clients and cancellation. | Align or document VM, JS and Wasm handling of `1`, `1.0`, `1e0` and invalid numbers. Test cancellation before sign-out, paused streams, delayed responses and fresh authentication on reconnect. |
| CLI and manifest | Preserve JSON v1 fields, error codes, exit status, coordinates, first-error mode and redaction. Avoid conflating diagnostics with a stale output. | Snapshot stdout and stderr separately, including Windows paths, CRLF and simultaneous policy failures. If introduced, multiple diagnostics must be opt-in and versioned. |
| Packages and tools | Publish compatible constraints for core, builder, runner, build API and SDK. Keep Dart 3.14 and Flutter 3.50.0 floors for this plan. | Run minimum and stable Flutter, both build APIs, both examples and a clean hosted consumer. Exercise lowest and latest allowed runtime versions. Treat standalone Dart as a separate packaging decision. |

**Proposed compatibility policy.** Use [Dart package versioning](https://dart.dev/tools/pub/versioning) for each package independently. Include generated constructors, model types, wire behavior, checked-in output, manifest defaults and CI reports in the change review. For 1.x, support the previous minor's generated client on the new runtime without regeneration. Verify regeneration with the matching builder and classify every intentional diff. Breaking public signatures, changed request semantics or removing a documented behavior require a major version after 1.0. A new diagnostic that breaks strict checks needs a release note and a deliberate opt-in or migration period. Do not promise this policy until tested.

### 4. Prove an upgrade and a rollback

Run these checks on **two successive candidates**, using the same fixtures.

1. **Install from scratch.** Test published artifacts and both examples with no dependency overrides. Compare hosted hashes. Run the [release checklist](../AGENTS.md) including the staged builder export. Test the previous generated client before regenerating. Classify source changes, request changes and runtime behavior separately.
2. **Keep an existing screen working.** Run the same synthetic screen through its original path, a decoder-only switch and rollback. Include mutations, a second reader, UI rebroadcasts, sign-out while a socket is reconnecting and a late response from the previous account. A paused subscription can still deliver a buffered event after close. Await cancellation and reject results from stale sessions.
3. **Verify breadth.** Repeat the [public API exercise](public-apis.md) on the same fixtures, recording network failures, metadata fallbacks and unsupported inputs separately. Compare the two enum policies, validation, generated code and offline decoding. Use private app trials only for internal decisions. Publish synthetic regressions.
4. **Measure costs.** Extend the [benchmark protocol](../benchmark/README.md) with cold CLI startup, a no-change build, one edited fragment, a full schema rebuild, decoding, list equality and app size. Use a fixed host, pinned dependencies, one warm-up and at least ten paired runs, alternating the baseline and candidate. Report medians and ranges. Recheck a repeatable slowdown above 10% and document acceptance or fix it. This is a proposed review threshold.
5. **Observe real onboarding.** Give five new users a project with an SDK and a local schema. Target four independent fixes within five minutes and four typed results within fifteen. Record blocked steps and abandoned attempts. Test a new app and an existing graphql_codegen app. Automatic checks verify commands. They cannot establish human onboarding time.

**Release decision** — no unresolved invalid generated code for supported inputs, silent data loss, cross-account delivery or unexplained compatibility regressions. Every advertised workflow needs a tested example, its known limits and a rollback path. A passing score on pub.dev or a growing download count cannot clear a correctness failure.

## Keep the first stable release focused

- **Useful after correctness fixes** — multi-error validation, schema change impact reports, a migration configuration preview, persisted document diffs and further cache diagnostics. These can land before 1.0 if the compatibility tests remain stable.
- **Defer unless a real migration requires them** — a native normalized cache, generated Flutter widgets, offline mutation queues, dedicated HTTP/2 or HTTP/3 controls, automatic persisted query negotiation, full federation and incremental delivery. Each introduces a substantial runtime or compatibility contract.
- **Release communication** — keep the [README](../README.md) focused on the first successful result. Show one proven advantage and one case where another package fits better. Refresh the [comparison](validation-comparison.md), [skill installation](agent-setup.md) and tested version matrix when the candidate is published. Only advertise 1.0 once the hosted pair and its upgrade checks pass.
