# Guard a nullable seat count

The form sends text, but the API expects a number. The [encoder](seats.dart)
returns null for invalid text. Without a guard, a typo could clear the stored
capacity. The [mapping](scalars.yaml) enables `rejectNullEncoding` for both
the [batch update](update.graphql) and the [single update](capacity.graphql).

Run these offline checks from the repository root. The SDL and introspection
snapshot list `id` and `capacity` in opposite orders. Both should pass the
audit and match the same generated single update.

```sh
for schema in example/patch/schema.graphql example/patch/schema.json; do
  dart run fetch_quest validate --schema "$schema" --scalars example/patch/scalars.yaml \
    --fail-on-scalar-risk example/patch/capacity.graphql example/patch/update.graphql
  dart run fetch_quest generate --schema "$schema" --scalars example/patch/scalars.yaml \
    --output example/patch/capacity.g.dart --check example/patch/capacity.graphql
done
dart run example/patch/update.dart
dart test test/patch_workflow_test.dart
```

The [workflow test](../../test/patch_workflow_test.dart) disables the guard
in a temporary copy. `--audit-scalars` reports `SetCapacity.$capacity` and
`UpdateShows.$shows[].capacity`. With `--fail-on-scalar-risk` the same
findings fail validation. Restoring the guard clears the audit, but
`--check` still fails until you regenerate without `--check`.

| Dart call | Variables sent for the single update |
| --- | --- |
| `SetCapacity()` | `{}` |
| `SetCapacity(capacity: Optional.value(null))` | `{"capacity":null}` |
| `SetCapacity(capacity: Optional.value('120'))` | `{"capacity":120}` |
| `SetCapacity(capacity: Optional.value('twelve'))` | Encoding fails at `SetCapacity.$capacity` before sending. |
