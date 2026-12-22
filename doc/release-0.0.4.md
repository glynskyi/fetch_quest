# Fetch Quest 0.0.4

## Connection behavior

- [Subscriptions](subscriptions.md#long-running-subscriptions) can now detect a silent native WebSocket without relying on data events. A separate setting restores the retry schedule after a stable subscription. The original defaults still apply.
- [HTTP requests](http.md) can ask for fresh headers and enforce a deadline. The [authentication example](../example/authenticated.dart) shares token acquisition between requests. A rejected edit gets one POST.
- [Framecast](https://github.com/glynskyi/fetch_quest/tree/main/example/showcase) uses ktx 2.0 to count the concrete GraphQL types returned by a live API. The query inspector shows the result as a chart above the operation and variables.

## Checks you can reproduce

Run these commands from the repository root on Flutter 3.50.0 or later.

```sh
flutter pub get
dart test test/subscription_web_socket_test.dart test/http_timeout_io_test.dart test/http_options_test.dart
dart test -p chrome test/subscription_browser_test.dart test/http_options_test.dart
dart run example/authenticated.dart
dart run benchmark/benchmark.dart
```

The native tests use loopback servers. One leaves a socket open without answering pings. Another keeps a quiet subscription alive, then checks cancellation. The HTTP server holds a mutation response open and observes the connection closing while a separate query completes. No external API credentials are required.

## Generation cost

The compiler resolves concrete types and conditional fields in one pass over a field group. The emitter reuses the set of reserved Dart identifiers across model classes. Both synthetic workloads produced byte-identical Dart on 0.0.3 and 0.0.4.

| Workload | 0.0.3 | 0.0.4 | Reduction in time |
| --- | ---: | ---: | ---: |
| Books | 1.161 ms | 0.922 ms | 20.6% |
| Catalog | 1.905 ms | 1.543 ms | 19.0% |

These are medians of five alternating runs per revision on one Apple silicon Mac with Dart 3.14.0 in JIT mode. A measurement covers validation and in-memory generation of 32 operations. Two baseline runs showed higher machine load. Every 0.0.4 run took less time than the fastest baseline run on its workload. Book decoding stayed at 0.17 µs per result at the reported precision. See the [benchmark protocol](../benchmark/README.md) for what the measurements exclude.
