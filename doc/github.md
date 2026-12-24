# Generate a Dart client from GitHub's public GraphQL schema

The [operations](../example/github/operations.graphql) use a shared fragment,
a field alias, nullable lists, the `RepositoryOwner` interface and the
`IssueOrPullRequest` union. The [generated Dart](../example/github/github.g.dart)
includes just the selected fields. You can run it without downloading the
schema again.

## Make four public requests

From the repository root, use a GitHub CLI already signed in to github.com.

```sh
flutter pub get
dart run example/github/public.dart
```

The [example](../example/github/public.dart) passes each JSON request to
`gh api graphql` on standard input. GitHub CLI handles authentication.
The program reads `glynskyi/fetch_quest` and `flutter/flutter`. It takes
one issue number and one pull request number from the Flutter result, then
runs the same generated `WorkItem` query for each. The two responses select
different Dart cases using the generated `__typename` discriminator.
Star counts, numbers and states change over time.

## Reproduce generation

Download the [full public schema](https://docs.github.com/en/graphql/overview/public-schema)
into the local build directory after running `flutter pub get`. No token is
needed for this step.

```sh
curl -fsSL https://docs.github.com/public/fpt/schema.docs.graphql -o .dart_tool/github.graphql
dart run fetch_quest validate --schema .dart_tool/github.graphql --allow-deprecated-implementations example/github/operations.graphql
dart run fetch_quest generate --schema .dart_tool/github.graphql --allow-deprecated-implementations --output example/github/github.g.dart --check example/github/operations.graphql
dart analyze --fatal-infos example/github
```

Expect two operations and one fragment. If the schema has changed, review
the difference before dropping `--check` to regenerate the client.

### Why use the flag?

The [GraphQL interface implementation rule](https://spec.graphql.org/September2025/#IsValidImplementation())
requires an interface field to be deprecated before an implementation can
deprecate it. GitHub's schema marked `Project.id` deprecated while `Node.id`
was still active. Fetch Quest checks the entire schema, including types the
queries do not select.

The flag skips this one check for the supplied schema. It leaves checks for
field types, arguments, invalid directives and the operations themselves in
place. The generator API accepts `allowDeprecatedImplementations: true`.
Omit the option for schemas that follow the rule.

## Use build_runner

In an app with the [builder installed](build_runner.md), put the schema
and operations under `lib/github/`. Save this manifest as
`lib/github/api.fetch_quest.yaml`.

```yaml
schema: lib/github/schema.graphql
operations: [lib/github/operations.graphql]
allow_deprecated_implementations: true
```

Run `dart run build_runner build`, then
`dart run fetch_quest generate --config lib/github/api.fetch_quest.yaml --check`.
Import `api.fetch_quest.dart` in place of `github.g.dart` in the example.
Both commands read the option from the manifest.
