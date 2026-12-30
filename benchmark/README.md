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
