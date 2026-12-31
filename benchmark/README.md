# Benchmark

Run `dart run benchmark/benchmark.dart` from the repository root after
`flutter pub get`. The inputs are synthetic and built before timing starts.

## Workloads

One compiler iteration processes **all 32 operations** in each workload.

- **Books** uses the example schema, 16 queries, 16 mutations and a shared
  fragment. This retains the original workload for comparisons with 0.0.1.
- **Catalog** extends the example schema. Its 16 queries return a list of
  `SearchHit` union members and its 16 subscriptions return a `Node` interface.
  Both use shared fragments, inline type conditions and aliases. The compiler
  also handles a variable default and merges nested selections guarded by
  `@include` and `@skip`.
- **Wide inputs** validates one document with four aliased calls per operation.
  The field has 100 optional arguments and a required filter with 100 optional
  fields. Each call supplies a single optional argument and a single optional
  filter field, alongside the required values. This exercises repeated lookups.

| Measurement | Timed work |
| --- | --- |
| Validate documents | `validateSources` parses the schema and documents, validates them and builds the operation models. |
| Generate Dart source | `generateSources` performs a fresh compilation, including validation, wire document printing and Dart emission. |
| Audit cache selections | Validate the same documents with `onCacheRisk` and count missing selections. |
| Generate with cache keys | Run the end-to-end generator with `addCacheKeys: true` and check the emitted source length. |
| Emit Dart source | The internal `emitDart` generates a complete library from a program compiled once outside the timer. |
| Decode book data | One generated `GetBook` decoder converts an in-memory object with eight authors to Dart models. |

The compiler measurements overlap. Use generation for the full in-memory cost
and emission to isolate the Dart writer. Subtracting validation from generation
would also include wire document printing. The benchmark excludes CLI startup,
file I/O, network traffic, subscription delivery and JSON parsing.

## Comparing revisions

Each row reports the median and range of nine batch averages in microseconds
per iteration after three warmup batches. Each batch runs 20 compiler iterations
or 20,000 decodes. Before timing, the harness checks for each operation class
and compares the complete source from two independent compilations. Timed
batches check validation completion, generated lengths or decoded field values.

Run each revision several times on the same idle machine with the same SDK,
dependencies and execution mode. Alternate revisions to reduce the effect of
machine load. Compare the same row and workload across runs, recording the Dart
version, generated size and source checksum. Investigate checksum changes before
attributing a timing difference to compiler speed. If the change is small
relative to run-to-run variation, report it as inconclusive. CI has no timing
thresholds.

## Equality and hashing

Run `dart run benchmark/equality.dart` to measure a `GraphQLResult` containing
512 generated `GetBookData` values, each with a list of 16 authors. The harness
decodes three independent batches before timing. It compares equal results,
compares results that differ only at the last of 8,192 authors, and hashes
one result. Each row uses 32 iterations per batch with the same warmup and
sampling as the compiler benchmark. The harness checks the hash against the
independently decoded copy. Dart hash codes may vary across runs.

## Nested scalar inputs

Run these commands from the repository root.

```sh
dart run benchmark/generate_scalar_inputs.dart --check
dart run benchmark/scalar_inputs.dart
```

Omit `--check` to regenerate `benchmark/scalar_inputs.g.dart` after a
generator or fixture change. The schema, operations and scalar mappings
live in `benchmark/generate_scalar_inputs.dart`.

Each iteration reads the generated `variables` getter for one mutation
containing 512 show patches. Every patch supplies a valid value for its
nullable capacity. Both custom scalar rows use a cheap nonnegative integer
codec and track indexed field paths for errors. Compare the default row with
`rejectNullEncoding: true` to measure the cost of checking for null results
on successful conversions. The built-in `Int` row uses no path tracking,
but also has a different list encoder and checks the signed 32-bit range.
Its timing gives context for the overall cost of custom scalar handling.

Before timing, the harness compares each operation's UTF-8 JSON variables
byte for byte with an independently constructed payload. The harness rotates
the starting row over three warmup and nine timed batches. Each batch runs
256 iterations per row and checks a position-weighted sum of all capacities
plus the patch count. The timer includes that traversal and excludes model
construction, JSON encoding and network I/O.

## Partial results

Run `dart run benchmark/partial_data.dart` to compare two ways of mapping a
decoded response to a book title. The first reconstructs a result using
the public constructor, which copies the error list and extensions map.
The second uses `mapData` to share their existing unmodifiable snapshots.
Both paths read the mapped title, two errors and the request ID. They
alternate order for three warmup and nine timed batches of 100,000 mappings.
The reported median and range exclude JSON parsing, network I/O and model
decoding. This measures mapping cost only.

## CLI and build_runner

Run `dart run tool/check_builder.dart 2.17.2` from a repository checkout to
time a cold build, an unchanged build and a fragment edit in a small temporary
consumer. Repeat with `2.16.2+1` for the previous build API. The check also
verifies incremental updates and compares the generated library with the CLI.

The following separate measurement used a larger fixture on macOS arm64,
Flutter 3.50.4, Dart 3.14.4, build_runner 2.17.2 and build 5.0.0. Two fresh
packages used the same dependency versions and local sources from
[4c3dc10](https://github.com/glynskyi/fetch_quest/commit/4c3dc10ebf7eccd864ea927eadeddd8d732509bd).
Each had a schema, a shared fragment and 32 single-query files. The 34
GraphQL files totaled 1,954 bytes. Each manifest used one custom scalar and
`unknown_enums: preserve`. Both workflows generated an identical 38,495-byte
library.

| Command | First run | Unchanged | Shared fragment edit |
| --- | ---: | ---: | ---: |
| `dart run fetch_quest generate --config …` | 456 ms | 144 ms | 163 ms |
| `dart run build_runner build` | 11,315 ms | 487 ms | 448 ms |

Measure process start to exit after resolving dependencies. The first run
includes tool compilation. For warm runs, alternate commands and take the
median of five samples for each case. Change a field alias in the shared
fragment for each edit and compare output bytes. A resident
`dart run build_runner watch` process took a median of 533 ms from save to
completed output, including file watcher latency. This used five edits after
one warm-up, polling every 5 ms. These numbers describe this fixture only.
An app that already runs other builders can measure the additional cost of
Fetch Quest by comparing the same build with and without its manifest.

## Paired release comparison

Run the following command **from a source checkout** with the Dart SDK bundled
with Flutter. The optional builder source must be present in `packages/`.
Results are local. Run on an idle host, retain stdout and report SDK, CPU,
revision and other concurrent work.

```sh
dart run benchmark/release.dart
```

[The harness](release.dart) creates two empty consumer projects in the system
temporary directory. The control pins hosted fetch_quest 0.0.31 and
fetch_quest_builder 0.0.25. The candidate overrides those two dependencies
with a temporary copy of this checkout. Both pin build_runner 2.17.2 and
build 5.0.0, then resolve with `dart pub get --offline`. The harness
rejects mismatched transitive dependency versions. Prime the pub cache
with these packages and their dependencies before running. The benchmark
does not install packages globally or edit the source checkout. It removes
its own work directory on exit.

The fixture uses sixteen named queries sharing one Book fragment. The SDL
also contains 128 unrelated object types. The first generation, analysis,
executable and JavaScript compilation are outside timed samples. One
discarded pair warms both build graphs. Ten measured pairs follow, switching
the starting consumer each time. Paired consumers see the same inputs.
The harness checks the generated bytes after each edit and runs a CLI
freshness check against the builder output in each trial.

| Measurement | Timed work |
| --- | --- |
| Fresh CLI | Start a new Dart VM on each package's source entry point, load the shared manifest, regenerate in memory and compare the file with `--check`. The pub and filesystem caches stay warm. This fixes the startup method across hosted and path sources. |
| Unchanged build | Start `dart run build_runner build` on an existing graph with unchanged input. Check that the generated bytes stayed identical. |
| Fragment edit | Toggle selection of the optional revision field in the shared fragment. Time the entire runner invocation that refreshes all sixteen queries. |
| Schema edit | Toggle the nullability of the selected title field. Time a runner invocation that reads the full local SDL and regenerates the affected library. The existing build graph remains in place. |
| Decode | Convert an in-memory object containing 16 books with eight authors each. Average 4,000 decodes in a compiled native process, excluding JSON parsing. |
| Compare pair | Average 6,000 pairs of comparisons. Each pair compares independently decoded equal shelves and then a shelf with a change in the final book. |

The [consumer](release_consumer.dart.in) also checks equality, hashing and
distinct object identities. Runtime measurements use the original generated
library, compiled once before any edit. Each process runs 100 untimed decodes
and comparisons before its measured batch. The output shows each raw sample
and each arm's median with minimum and maximum. The percentage is the change
between medians, with positive time changes representing slower runs. Repeat
a slowdown over 10% under quieter conditions before attributing it to a
specific code path.

Sizes count bytes once for generated Dart, a native Dart executable and
minified JavaScript compiled with `dart compile js -O2 --no-source-maps`.
These measure the small benchmark program, including the native runtime in
the executable. They do not predict a Flutter app's download size, widget
tree, rendering performance or network latency.

### Local 1.0 candidate results

The comparison ran on an Apple M4 with macOS arm64, Flutter 3.50.4,
Dart 3.14.4, build_runner 2.17.2 and build 5.0.0 on 31 December 2026.
The hosted column uses core 0.0.31 and builder 0.0.25. The candidate uses
local 1.0.0 sources for both packages. Other development work was running
on this host. Ranges include those fluctuations.

The first candidate passed a mapped iterable directly to
`List.unmodifiable`. Median nested decoding time rose from 5.57 to
11.52 µs. An isolated comparison traced the cost to list construction.
The revised generator fills a fixed-length list before freezing it. This
preserves the read-only response contract. We repeated all ten pairs with
the revised generator and a fresh control.

| Measurement | Hosted median (min–max) | Revised candidate median (min–max) | Change |
| --- | ---: | ---: | ---: |
| Fresh CLI (ms) | 6,764.49 (2,096.18–13,201.58) | 5,753.75 (1,968.60–8,090.42) | −14.9% |
| Unchanged build (ms) | 2,243.59 (1,069.11–3,335.87) | 1,758.39 (863.31–2,503.82) | −21.6% |
| Fragment edit (ms) | 1,693.64 (1,160.53–10,632.71) | 1,567.59 (869.89–2,033.11) | −7.4% |
| Schema edit (ms) | 1,850.11 (945.25–6,754.06) | 1,635.36 (830.53–2,640.15) | −11.6% |
| Decode (µs) | 9.74 (7.15–12.89) | 9.42 (7.36–10.73) | −3.3% |
| Compare pair (µs) | 47.94 (20.78–90.95) | 47.69 (25.82–83.48) | −0.5% |

The first run also flagged CLI startup (+11.2%) and comparison (+10.7%).
None of the three slowdowns recurred. Load increased substantially during
the repeat, and every range overlaps. The timing data are too noisy to
establish a speed improvement. For a release budget, rerun on an idle
machine and substitute your own schema and operations.

| Artifact | Hosted bytes | Revised candidate bytes | Difference |
| --- | ---: | ---: | ---: |
| Generated Dart for 16 queries | 30,534 | 31,110 | +576 |
| Native executable | 5,781,328 | 5,781,328 | 0 |
| Minified JavaScript | 56,702 | 57,029 | +327 |
