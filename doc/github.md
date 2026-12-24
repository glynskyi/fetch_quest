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

## Refresh a pull request when an event arrives

[GitHub's GraphQL API](https://docs.github.com/en/graphql/guides/forming-calls-with-graphql)
exposes queries and mutations. Its separate
[Event Streams preview](https://docs.github.com/en/integrations/how-tos/using-github-event-streams)
delivers pull request notifications over Server-Sent Events (SSE).
The [watch example](../example/github/watch.dart) passes each nonempty input
line to `watchQuery` as a signal. Only the command arguments select the pull
request. The generated `WorkItem` query reads its current state.

Try a simulated event first. This still reads a public pull request through
`gh api graphql` and needs no Event Streams access.

```sh
printf 'review\n' | dart run example/github/watch.dart flutter flutter 199333
```

Expect an initial snapshot and a refresh. Both lines may show the same
merge status. Events arriving during one request share a single pending
refresh. Each read has a 20-second timeout.

For live events, use GitHub CLI 2.105.0 or later with an enabled account.
Run `gh event subscription list` and choose an existing subscription to a
public pull request. Set `ID` to its ID and use the matching owner, repository
and pull request number.

```sh
gh event listen --subscription "$ID" --count 3 --timeout 90s --jq .type |
  dart run example/github/watch.dart "$OWNER" "$REPO" "$NUMBER"
```

[`gh event listen`](https://cli.github.com/manual/gh_event_listen) stops
after three events or exits with status 8 on timeout. The subscription
remains yours to manage. The initial query can run before the listener
attaches. GitHub skips events during disconnects, so in an application
signal a refresh on each successful connection as well.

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
