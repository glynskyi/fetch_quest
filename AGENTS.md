# Fetch Quest releases

Run `dart run tool/check_builder.dart 2.16.2+1` and repeat with `2.17.2` for
the two supported build APIs. Check the adapter and its nested example in
`packages/fetch_quest_builder` separately. Use local overrides as shown in
the CI workflow when testing unreleased core changes. Before publishing
the builder, remove those overrides, resolve hosted dependencies and verify
the example with `dart run build_runner build --only-check` and
`dart run fetch_quest generate --config lib/books/api.fetch_quest.yaml --check`.

For each release, verify both the minimum Flutter SDK and stable. Run analysis,
tests, both example generation checks, the offline examples, the benchmark and
the pub dry run. Check the archive for unintended files before publishing.

After each publication, run a separate agent against the exact hosted version.
Use a new temporary workspace and the consumer instructions in
`.local/consumer.md` when available. Leave the source app untouched. Verify the
lockfile, generation, analysis and mocked execution, including custom scalars
and streams. Keep consumer data and reports private. Report migration blockers
and propose a short list of fixes for the next version. Use synthetic fixtures
for public regression tests.
