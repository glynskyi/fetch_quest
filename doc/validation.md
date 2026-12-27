# Validation errors in CI

Use `validate --json` to decide how to handle a failure without parsing
a compiler message. The command stops at the first error and leaves generated
Dart files untouched.

```sh
dart run fetch_quest validate --json --schema schema.graphql books.graphql
```

For example, save this schema as `schema.graphql` and
`query Read { title }` as `books.graphql`.

```graphql
enum Format { HTML TEXT }
type Query {
  title(style: Format = "HTML"): String
}
```

GraphQL expects the enum member `HTML` without quotes. The command exits
with code 1 and writes one JSON object to stdout. Shown here with indentation.

```json
{
  "version": 1,
  "status": "invalid",
  "summary": null,
  "metadataWarnings": [],
  "scalarAudit": null,
  "error": {
    "code": "invalidEnumDefault",
    "file": "schema.graphql",
    "line": 3,
    "column": 9,
    "owner": "Query.title(style:)"
  }
}
```

Run the command without `--json` locally for the diagnostic and suggested
correction. With a manifest, use `dart run fetch_quest validate --json
--config lib/books.fetch_quest.yaml` before the build.

## Read the report

Check `version` and `status` first. Version 1 reports with status `invalid`
or `inputError` include an `error` object starting in Fetch Quest 0.0.20.
For either status the process exits with code 1. Treat unknown codes and
missing details as a failed check. Ignore extra fields.

| `error.code` | What to check |
| --- | --- |
| `graphqlSyntax` | GraphQL syntax in the schema or a document |
| `graphqlValidation` | Schema definitions and the rules for operations and fragments |
| `invalidDefault` | A default value and its declared input type |
| `invalidEnumDefault` | An enum default, including defaults inside input objects and lists |
| `invalidIntrospection` | The JSON snapshot and the metadata needed to convert it to SDL |
| `invalidConfig` | The manifest, file paths and operation patterns |
| `invalidScalarMapping` | The scalar mapping file and codec configuration |
| `invalidInput` | Other invalid input. Rerun locally for details. |
| `inputError` | The filesystem path and read permissions |

Only `code` is required. Use the other fields when present.

- `file` identifies an input. An absolute path can be shortened to its
  filename. Treat this string as a display label.
- `line` and `column` start at 1. The location can point to the
  argument, variable or field name, as it does for `style` above.
  When `convertedSdl` is true, the
  coordinates refer to the GraphQL text returned by
  [`importIntrospection`](../README.md#import-a-schema). The JSON snapshot
  itself has different line numbers.
- `owner` identifies a default by its GraphQL name and path.
  In `Read.$options[0].styles[1]`, the failure concerns the second style of
  the first options object. List indices start at zero.

The error object omits source excerpts, literal values and raw exception
messages. Reports can still identify files, operations and schema fields.
Keep them with your project's build logs.

A successful validation exits with code 0 and status `valid`. The optional
scalar audit can instead produce `scalarRisk` and exit 1 when
`--fail-on-scalar-risk` is enabled. That report has a completed summary and
[audit results](scalars.md#json-validation-report). Help and command usage
errors use text output. Usage errors exit with code 64.
