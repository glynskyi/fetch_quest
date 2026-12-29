# Annotate scalar risks in GitHub Actions

Copy [scalar_annotations.dart](../example/scalar_annotations.dart) to
`tool/scalar_annotations.dart`. The script uses only the Dart SDK. Add this
step after resolving dependencies, with the package at the repository root.
Use the path to your own manifest.

```yaml
- name: Review scalar encoders
  shell: bash
  run: |
    set -eo pipefail
    dart run fetch_quest validate --config lib/books/api.fetch_quest.yaml \
      --group-scalars --json |
      dart run tool/scalar_annotations.dart
```

The script emits one [workflow command](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands#setting-a-warning-message)
per scalar, in report order. Each warning points to the YAML key and lists
up to three affected inputs. For example, disabling the guard in the
[batch update mapping](../example/patch/scalars.yaml) would produce this
warning for `update.graphql`.

```text
::warning file=example/patch/scalars.yaml,line=2,col=3::SeatCount accepts a null encoder result at 1 position (e.g. UpdateShows.$shows[].capacity). Consider rejectNullEncoding: true.
```

Add `--fail-on-scalar-risk` to **validate** to fail the step on risks. The
script converts a complete `scalarRisk` report to error annotations and
exits successfully. Keep `pipefail` so the validator's exit status of 1
still fails the step. An advisory audit with risks exits successfully.
A clean audit prints nothing.

## Combine manifests that share a mapping

Pass one grouped JSON file per manifest as a positional argument. For
example, if both the books and orders manifests use `lib/shared/scalars.yaml`,
run both validators from the repository root and keep their exit status.

```yaml
- name: Check shared scalar encoders
  shell: bash
  run: |
    set -eu
    reports=$(mktemp -d "$RUNNER_TEMP/scalars.XXXXXXXX")
    status=0
    for api in books orders; do
      dart run fetch_quest validate --config "lib/$api/api.fetch_quest.yaml" \
        --group-scalars --json --fail-on-scalar-risk \
        > "$reports/$api.json" || status=$?
    done
    dart run tool/scalar_annotations.dart "$reports/books.json" "$reports/orders.json"
    exit "$status"
```

Saving a nonzero validator status lets the helper annotate strict risks
before the step fails. With `set -e`, a helper failure also fails the step,
even when both validators succeeded. With no arguments the helper reads
one report from stdin.

Combine only reports produced from the same project root. The helper
matches the exact project-relative path, line, column and scalar across
reports. The first occurrence sets the output order. Any `scalarRisk`
occurrence makes that annotation an error. Each annotation shows up to
three distinct paths in argument and report order.

When every group lists all its paths, the merged count is the number of
distinct paths. A group with more than three positions hides some paths,
so a merged annotation says “at least” and uses the larger of the highest
individual count and the number of distinct paths seen. This avoids
counting overlapping positions twice. Single groups keep their exact count.

## Keep a baseline per manifest

During a migration, the same input can disappear from books and appear in
orders. The merged warning can stay identical. Compare the full list of
positions for each manifest separately, even when both use the same mapping.

Copy [scalar_baseline.dart](../example/scalar_baseline.dart) to
`tool/scalar_baseline.dart` alongside the annotation helper. Follow the
[baseline instructions](scalars.md#compare-scalar-findings-in-ci) once per
manifest. Save the reviewed rows as `lib/books/scalar-risks.txt` and
`lib/orders/scalar-risks.txt`. Commit an empty file for a clean audit.

Use this step in place of the strict check above while you have reviewed
risks. Run both audits against the same checkout.

```yaml
- name: Compare scalar baselines and annotate shared mappings
  shell: bash
  run: |
    set -euo pipefail
    reports=$(mktemp -d "$RUNNER_TEMP/scalars.XXXXXXXX")
    trap 'rm -rf "$reports"' EXIT
    apis=(books orders)
    grouped=()
    for api in "${apis[@]}"; do
      config="lib/$api/api.fetch_quest.yaml"
      dart run fetch_quest validate --config "$config" --audit-scalars --json |
        dart run tool/scalar_baseline.dart > "$reports/$api.txt"
      dart run fetch_quest validate --config "$config" --group-scalars --json \
        > "$reports/$api.json"
      grouped+=("$reports/$api.json")
    done
    dart run tool/scalar_annotations.dart "${grouped[@]}"
    status=0
    for api in "${apis[@]}"; do
      diff -u "lib/$api/scalar-risks.txt" "$reports/$api.txt" || status=$?
    done
    exit "$status"
```

Both validators run in advisory mode. A validation or helper failure stops
the step before any comparisons. Only the grouped reports go to the
annotation helper, once, in manifest order. The loop prints every diff and
keeps a failed check even if a later baseline matches. A missing baseline
also fails the step. The temporary directory is removed on exit.

Review additions and removals in the affected manifests. Keep the baselines
and logs private if the operation names or input paths are sensitive.
Once all baselines are empty, use the strict check above.

## Locations and input errors

Use project-relative mapping paths for accurate links. Validation shortens
absolute paths to filenames. Two different files can then appear as
`scalars.yaml` at the same line and column. The helper still shows both
locations and keeps their counts and severity separate.

Starting in 0.0.24, grouped reports mark a mapping at the project root
with `mappingFileIsRelative: true`. The helper combines bare filenames only
when both reports have this marker. Older version 1 reports still combine
paths such as `lib/shared/scalars.yaml`. Reports without coordinates get
a file-level annotation. When the report withholds the filename the
annotation has no file or coordinates. Both cases stay separate.

The script checks every [grouped report](scalars.md#json-validation-report)
before printing. An unreadable file, failed validation, skipped or detailed
audit, unsupported version, malformed group or unsafe file label produces
a fixed diagnostic on stderr and exit status 1. Run validation locally
without `--json` for details. The script ignores free-form warnings and
extra fields. Keep CI logs private if file labels or GraphQL names are
sensitive.
