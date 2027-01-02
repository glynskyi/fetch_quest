# Generate GraphQL libraries with build_runner

Use `fetch_quest_builder` to regenerate Dart alongside your other builders or
watch GraphQL files as you edit. The standalone Fetch Quest CLI can read the
same manifest without either development dependency.

## Set up one library

Use Flutter 3.50.0 or later with Dart 3.14 or later. Run these commands
from the package root.

```sh
flutter pub add 'fetch_quest:^1.0.0'
flutter pub add 'dev:fetch_quest_builder:^1.0.0' 'dev:build_runner:^2.16.2+1'
```

Create `lib/graphql/schema.graphql` with `type Query { title: String! }` and
`lib/graphql/read.graphql` with `query ReadTitle { title }`. Save this manifest
as `lib/api.fetch_quest.yaml`.

```yaml
schema: lib/graphql/schema.graphql
operations:
  - 'lib/graphql/**/*.graphql'
unknown_enums: preserve
```

```sh
dart run build_runner build
dart analyze lib
```

Import `api.fetch_quest.dart` from another file in `lib/` to use `ReadTitle()`.
Each manifest produces one sibling library. Reserve that path for generated
code because the runner can replace manual edits.

- `schema` accepts SDL or a local [introspection snapshot](../README.md#import-a-schema)
  with a `.json` suffix. Both workflows use the same conversion. Warnings
  identify metadata that the server or introspection query omitted.
- Paths start at the package root and use forward slashes. Each operation
  pattern must match at least one `.graphql` or `.gql` document. The schema
  is skipped and overlapping matches are read once.
- Include shared fragments in the same manifest as the operations using them.
  Use a separate manifest for each independent schema.
- Set `add_cache_keys: true` to include unaliased type names and entity keys
  in generated requests. The default is `false`. Use `cache_keys` for
  [custom key fields](cache.md#match-the-stores-key-policy). Run
  `dart run fetch_quest validate --config lib/api.fetch_quest.yaml --group-cache --cache-operations`
  to review missing paths and conflicts per operation. Add
  [`--fail-on-deprecated-cache-key`](validation.md#enforce-cache-policy-in-ci)
  to the validation command to reject active deprecated keys. Keep the generation settings in the
  manifest so watch builds and CLI checks use the same policy.
- `unknown_enums` defaults to `reject`. Choose [`preserve`](enums.md) to keep
  unfamiliar values. Add `scalars: lib/scalars.yaml` for [custom codecs](scalars.md).
  Relative Dart imports in that mapping resolve from the generated file.
- For a [schema like GitHub's](github.md) that deprecates a field while the
  corresponding interface field remains active, add
  `allow_deprecated_implementations: true`. The default is `false`.

## Edit and verify

When adding or removing a builder in a project with several generators, start
with a full `dart run build_runner build` and review the generated files. A
fresh build can remove old outputs before regenerating only the filtered
subset. Check that other generated libraries still exist before analyzing.

For live updates to just this library, filter by **output** path. A second
runner build can stop an active watcher in the same package.

```sh
dart run build_runner watch --build-filter='lib/api.fetch_quest.dart'
```

For a [pub workspace](https://dart.dev/tools/pub/workspaces), add `--workspace`
to build or watch all member packages. Relative filters still select the
current package. Use `--build-filter='package:books/api.fetch_quest.dart'` to
select the output under `lib/` in package `books`.

In CI, run `dart run build_runner build --only-check` to fail on differences
without updating checked-in outputs. If outputs are absent from version
control, run a normal build before analysis and tests. To validate or check
one manifest while a watcher is running, use the CLI.

```sh
dart run fetch_quest validate --config lib/api.fetch_quest.yaml
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
```

For standalone generation, omit `--check` and let the CLI write the library.

Use `dart run fetch_quest validate --config lib/api.fetch_quest.yaml --json`
to [locate a validation failure](validation.md) in CI. The CLI reads the
same manifest as the builder. Keep the report separate from build logs
so a JSON reader can process it directly.

## Check a project with other generators

A build filter selects targets. In a project with checked-in Drift or
injectable output, a filtered `--only-check` can still flag files owned by
those builders. Check the listed paths. Leave other generators' files in
place. To check GraphQL alone, run `generate --check` once per manifest.

For a full check of the committed revision, start at the repository root.
Run the following in a shell with the project's Flutter SDK on `PATH`.
In a monorepo, change into the app package inside the copy before resolving.

```sh
set -e
trial=$(mktemp -d)
git clone --quiet --local --no-hardlinks . "$trial/app"
cd "$trial/app"
flutter pub get
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
dart run build_runner build --only-check
```

The copy includes the last commit and omits uncommitted edits. Use the same
dependency lock and builders as CI. If the CLI passes and the full build
flags another generator, investigate its inputs in the copy. A passing
GraphQL check covers only that manifest.

## Troubleshoot stale output after an upgrade

Check the exit status of `build_runner build --only-check`. The summary
can count outputs that a build would change. This command leaves the files
on disk untouched. To inspect one library, run
`dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check`.

An upgrade can change generated Dart even when the schema and operations
stay the same. For example, Fetch Quest 0.0.8 added signed 32-bit checks
for GraphQL `Int` fields. Update the core and builder constraints together
and run `flutter pub get`.

A change to introspection metadata alone can also make a library stale.
For example, switching `BookKey.isOneOf` from `false` to `true` in a JSON
snapshot replaces an ordinary input class with a sealed choice, even
when the input fields and operations stay the same.

The builder tracks the [scalar mapping](scalars.md#prevent-accidental-clears)
referenced by the manifest. Changing only `rejectNullEncoding` from `false`
to `true` or back changes the generated encoder for a nullable input like
`BookPatch.updated: Timestamp`. Non-null inputs already reject null results.
Regenerate after editing the mapping. You can leave the GraphQL files untouched.

If two manifests both use that mapping for nullable inputs, a single
`build_runner build` updates both clients. A third manifest using a separate
copy of the mapping keeps its original output. Run the CLI's `--check`
against each manifest to verify them individually. You can
[combine the grouped reports](scalar-annotations.md#combine-manifests-that-share-a-mapping)
to annotate a shared scalar key once in GitHub Actions.

Use the exit code and file diagnostics in CI. With `--only-check`, the
runner can print `wrote 1 output` when it computed a replacement in memory.
`I lib/api.fetch_quest.dart` means the file differs from the expected output.
An `M` means the file is missing. Both cases return exit code 1 and leave
the file unchanged or absent. The CLI's `--check` also exits with code 1
for stale or missing output and leaves files untouched. Both checks exit
with code 0 when the generated bytes match.

To find the first differing line before regenerating, run the CLI against
the same manifest.

```sh
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
```

For example, if the CLI reports `first difference on line 37`, open
`lib/api.fetch_quest.dart` at line 37. The CLI omits the source text.
If it points to line 1 and the header looks unchanged, check for a
UTF-8 byte order mark. If the CLI reports
`only line endings differ, expected LF`, check whether Git or your editor
converted the file to CRLF.

Run one normal build, then repeat both checks and review the diff.

```sh
dart run build_runner build
dart run build_runner build --only-check
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
git diff -- lib/api.fetch_quest.dart
```

## Read files outside lib/

If the GraphQL files live in `graphql/` at the package root, replace
`lib/graphql/` with `graphql/` in both manifest paths. Add that folder to
[target sources](https://pub.dev/packages/build_config) in `build.yaml`.
An explicit list replaces the defaults, so keep any other folders your
builders need. The optional `generate_for` list selects **input manifests**.
Fetch Quest settings belong in each manifest.

```yaml
targets:
  $default:
    sources:
      - lib/**
      - test/**
      - graphql/**
      - pubspec.*
      - $package$
    builders:
      fetch_quest_builder:
        generate_for:
          - lib/api.fetch_quest.yaml
```

## Runner versions

The adapter accepts `build >=4.0.11 <6.0.0`. The runner constraint above
allows both tested pairs, `2.16.2+1` with `build 4.0.11` and `2.17.2` with
`build 5.0.0`. Let pub select a compatible pair with your other generators.

[Recent releases](https://pub.dev/packages/build_runner/changelog) made
ahead-of-time compilation the default for builds and watches in 2.14.
The first compilation costs extra time and later runs reuse it. Version
2.16 added `--only-check`. Version 2.17 skips watch events that cannot affect
outputs, and 2.17.2 avoids formatting the internal build script on every run.
The [Dart team's benchmarks](https://github.com/dart-lang/build/pull/4405)
measure `built_value` builds. To time your project, compare a first build,
an unchanged build and a fragment edit with `--verbose-durations`.

## Instructions for coding agents

Copy this block into your project instructions and adjust the paths.

```text
Run commands from the Flutter package root. Read lib/api.fetch_quest.yaml
before editing GraphQL. Edit the inputs and leave *.fetch_quest.dart to
the generator. Validate with
dart run fetch_quest validate --config lib/api.fetch_quest.yaml
If a watcher is active, wait for it to finish. Otherwise run
dart run build_runner build --build-filter='lib/api.fetch_quest.dart'
Verify with
dart run fetch_quest generate --config lib/api.fetch_quest.yaml --check
Run dart analyze lib and the affected tests. Report any failing command
and its diagnostic. Keep schema contents and response data private.
```
