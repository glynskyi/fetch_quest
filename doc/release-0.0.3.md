# Fetch Quest 0.0.3 results

[Published package](https://pub.dev/packages/fetch_quest/versions/0.0.3) · [Tagged source](https://github.com/glynskyi/fetch_quest/tree/v0.0.3) · [CI checks](https://github.com/glynskyi/fetch_quest/actions/runs/50940751775)

The [books example](../example/example.dart) shares a single mapper across a query and a mutation. The [catalog example](../example/catalog.dart) handles an enum member added by a newer server. [Framecast](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) uses both features in a live Flutter app.

The minimum and stable SDKs passed 207 VM tests and a Chrome test for the native-only WebSocket header option. A local server forced a disconnect and checked that a new connection received fresh upgrade headers and connection parameters. These tests do not establish event delivery guarantees during a disconnect.

## Generation cost

We alternated three runs of each version on the same Apple silicon Mac, using Dart 3.14.0 in JIT mode and identical dependency versions. The table shows the median of the three run medians. Each iteration validates and generates a complete library with 32 operations. The [benchmark](../benchmark/README.md) excludes process startup, file access and network requests.

| Workload | 0.0.2 | 0.0.3 | Generated Dart code units, before → after |
| --- | ---: | ---: | ---: |
| Books | 1.108 ms | 1.151 ms | 48,516 → 50,920 |
| Catalog | 1.811 ms | 1.903 ms | 111,880 → 113,856 |

With shared interfaces in the output, generation took 3.9% longer on Books and 5.1% longer on Catalog in this comparison. The book decoder took 0.17 µs per result on both versions. These are local observations on synthetic data. Use the same workload and SDK when comparing changes.

## Priorities for 0.0.4

1. Detect silent native WebSocket connections. Test a peer that stops responding, a quiet but healthy subscription and cancellation while awaiting a response.
2. Evaluate an opt-in way to restore a retry budget after a stable connection. Keep a bound on consecutive failures and verify that terminal authentication failures stop retries.
3. Demonstrate how to refresh credentials on HTTP requests using an injected client. Include concurrent requests, timeout handling and a mutation that must run only once.
4. Profile fragment analysis and emission on both workloads. Check generated source, compilation and mapper behavior alongside timing.

These are planned improvements. The [current transport](subscriptions.md) uses a finite list of reconnect delays for the lifetime of a subscription.
