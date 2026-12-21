# Benchmark

Run from the repository root with `dart run benchmark/benchmark.dart`.

- Validation and generation each process 16 queries and 16 mutations in three
  GraphQL files, including a shared fragment. Both use the example schema and
  include parsing and validation. Generation also emits Dart source.
- Decoding calls the generated `GetBook` operation on an in-memory data object
  with eight nested authors. It measures conversion to Dart models. HTTP and JSON
  parsing are outside the measured workload.

Each measurement discards three warmup batches and reports the median and range
across nine timed batches, in microseconds per iteration. Batch checksums verify
that each run produces the expected result. The separate source checksum helps
identify changes to the generated benchmark output. Compare timings on the same
machine and Dart version. The benchmark has no timing thresholds.
