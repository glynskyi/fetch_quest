# Framecast

A Flutter example for [Fetch Quest](https://pub.dev/packages/fetch_quest/versions/0.0.16) that explores the public [AniList GraphQL API](https://docs.anilist.co/guide/graphql/). Select an anime or manga poster to compare audience scores, open its synopsis and inspect the request that populated the screen.

![Framecast showing live titles and a score histogram](screenshots/catalog.jpg)

[Phone layout](screenshots/phone.jpg) · [Query inspector](screenshots/inspector.jpg)

## Run

Use Flutter 3.50.0 or later with Dart 3.14 or later. This standalone app uses hosted `fetch_quest` 0.0.16 and [fetch_quest_builder 0.0.10](https://pub.dev/packages/fetch_quest_builder/versions/0.0.10). Generated Dart is checked in, so you can run it straight away.

```sh
cd example/showcase
flutter pub get
flutter run -d chrome
```

For a native build, use `flutter run -d macos` or select an Android or iOS device with `flutter devices`. Use your own signing team for a physical iOS device.

No API key or account is required. The app contacts `https://graphql.anilist.co` and loads artwork from AniList's CDN. A network connection is required. Consult the [API terms](https://docs.anilist.co/guide/terms-of-use) and [rate limits](https://docs.anilist.co/guide/rate-limiting) before adapting the example.

## What to try

1. Switch between **Anime** and **Manga**, pick a ranking and try the next page. Each request asks for up to 12 titles.
2. Select a poster. The featured title and score histogram change together using data already in the response. Hover over a bar or tap it to see its vote count.
3. Open **Query**. The chart counts the activity types in the response. Compare the slices with the GraphQL types listed in **Community pulse**. Below the chart you can inspect the variables and formatted operation. The copy buttons preserve the wire query and variable JSON.
4. On the first page, scroll to **Community pulse**. List updates and posts come from the same GraphQL union. The example requests timestamps and engagement counts without retrieving names, messages or post text.
5. Search for a title and press Enter. Open **Query** again. The optional search variable is now present and `withPulse: false` skips the two activity selections.

![Query inspector showing the received union types and generated document](screenshots/inspector.jpg)

## How the example works

- [Schema](graphql/schema.graphql) is an excerpt of the public SDL. [Discover](graphql/operations.graphql) uses aliases, a shared fragment, variables, `@include` and inline type conditions. The compiler selects `__typename` on abstract lists.
- [Generated Dart](lib/data/operations.fetch_quest.dart) supplies the typed constructor, request document and sealed response cases. [Catalog](lib/data/catalog.dart) switches over the variants. It samples posts separately because list updates dominate the public feed, and deduplicates entries by ID. Unknown variants get a fallback row.
- The same `PostStats` fragment appears in two activity lists. Both generated text post classes implement `FragmentPostStats`, so one `_postStats` function maps them to a row.
- With `unknown_enums: preserve`, a new format from AniList reaches the `MediaFormatUnknown` branch. The app displays its wire name with spaces in place of underscores. The [data tests](test/data_test.dart) simulate this case.
- [ktx 2.0.1](https://pub.dev/packages/ktx/versions/2.0.1) indexes sparse score buckets with `associateBy`, counts activities per union type with `groupingBy(...).eachCount()` and totals votes and activities with `sum`. [plot_twist](https://pub.dev/packages/plot_twist) renders the [interactive chart](lib/score_chart.dart).
- [vicodin 2.0.0](https://pub.dev/packages/vicodin/versions/2.0.0) provides one GraphQL client and catalog per component in [main.dart](lib/main.dart). When the screen unmounts or the component changes, Framecast disposes the old component and closes the client it created. [Widget tests](test/app_test.dart) override the client with a borrowed value and close it themselves.
- The app and smoke test share an 18-second `requestTimeout`. If a query times out, the UI offers a manual retry. The app ignores responses superseded by later searches.
- `Catalog.load` uses `mapData` to return a `GraphQLResult<Snapshot>` with all GraphQL errors, paths and extensions intact. Framecast shows partial titles with every warning. A missing catalog or an empty page with errors offers a retry. An empty page without errors shows the empty state.

## Regenerate and test

The CLI and builder read [one manifest](lib/data/operations.fetch_quest.yaml). [build.yaml](build.yaml) makes the top-level `graphql/` directory visible to the runner. After editing the schema or operation, run either generation command from this directory.

```sh
dart run fetch_quest generate --config lib/data/operations.fetch_quest.yaml
# Or run all builders
dart run build_runner build
```

For continuous generation use `dart run build_runner watch`. With the watcher stopped, verify both workflows without writing generated files.

```sh
dart run fetch_quest validate --config lib/data/operations.fetch_quest.yaml
dart run fetch_quest generate --config lib/data/operations.fetch_quest.yaml --check
dart run build_runner build --only-check
dart analyze --fatal-infos
flutter test
```

The tests use local responses to make the fixtures repeatable. For a live check, run `dart run tool/smoke.dart`. It sends one request and checks the catalog, score buckets and union types. The public dataset and service availability can change.

Framecast is an independent educational example. Artwork and catalog data come from AniList and belong to their respective owners. [Manrope](https://github.com/google/fonts/tree/main/ofl/manrope) is bundled under the [SIL Open Font License](assets/OFL.txt).
