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

Use repository-relative mapping paths for accurate links. Older version 1
reports without coordinates get a file-level annotation. When the report
withholds the filename the annotation has no file or coordinates.

The script checks the entire [grouped report](scalars.md#json-validation-report)
before printing. A failed validation, skipped or detailed audit, unsupported
version, malformed group or unsafe file label produces a fixed diagnostic
on stderr and exit status 1. Run validation locally without `--json` for
details. The script ignores free-form warnings and extra fields. Keep CI
logs private if file labels or GraphQL names are sensitive.
