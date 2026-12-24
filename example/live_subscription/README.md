# Stream Oslo transit updates

Run this optional network example on the Dart VM from the repository root.

```sh
dart run example/live_subscription/transit.dart
```

[Entur's open Vehicle Positions service](https://developer.entur.no/docs/open-services/vehicle-positions)
streams public transport updates over WebSocket. The generated `WatchLines`
subscription sends a bounding box around the Oslo region and requests only public
line codes. Each printed batch contains updates received together, so a line
can appear again in the next batch.

The client uses `graphql-transport-ws` and cancels after two nonempty batches.
A quiet service or network failure can cause a timeout after 20 seconds without
a batch. No account or API key is needed. The example sends
[`ET-Client-Name`](https://developer.entur.no/docs/getting-started#client-identification-et-client-name)
during the native WebSocket upgrade and in `connection_init`. Use your own
client name when adapting the example.

The local schema contains just the relevant fields. Check the generated Dart
offline from the repository root, or omit `--check` to regenerate it.

```sh
dart run fetch_quest generate \
  --schema example/live_subscription/schema.graphqls \
  --output example/live_subscription/transit.g.dart \
  --check example/live_subscription/transit.graphql
```
