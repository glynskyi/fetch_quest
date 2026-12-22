# Fetch Quest releases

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
