# Download a GraphQL schema

Run `fetch-schema` when you want to refresh a local introspection snapshot.
Set `GRAPHQL_TOKEN` in your shell or CI secret store to the token alone.
Use the variable's **name** on the command line.

```sh
dart run fetch_quest fetch-schema \
  --endpoint https://api.example.com/graphql \
  --token-env GRAPHQL_TOKEN \
  --output lib/books/schema.json
```

The command sends `Authorization: Bearer <token>`. Omit `--token-env` for
a public endpoint. For an API key, use `--header-env X-Api-Key=BOOKS_API_KEY`.
Repeat `--header-env` for additional headers. For a different authorization
scheme, use `--header-env Authorization=BOOKS_AUTH` with the complete header
value in `BOOKS_AUTH` and omit `--token-env`. Header names must be unique
regardless of case. Values must be nonempty printable ASCII.

## Use the snapshot offline

The JSON file works directly with the CLI and builder. In a manifest beside
the file, set `schema: schema.json`. To check an operation and generate Dart
without a manifest, run the following commands.

```sh
dart run fetch_quest validate --schema lib/books/schema.json lib/books/lookup.graphql
dart run fetch_quest generate --schema lib/books/schema.json \
  --output lib/books/lookup.g.dart lib/books/lookup.graphql
```

Use `import-schema --input lib/books/schema.json --output lib/books/schema.graphqls`
to review the schema as SDL. Validation, generation and builds never refresh
the snapshot. In CI you can run those steps without giving them API secrets.

## What a refresh does

- Use HTTPS. HTTP is accepted only for loopback development servers.
  URLs with credentials, query strings or fragments are rejected. The CLI
  refuses redirects. Use the final endpoint directly.
- Two POST requests share one timeout of 30 seconds. Set `--timeout-seconds`
  to an integer from 1 to 300. Each decoded response is limited to 32 MiB.
- The first request checks the available introspection fields. The second
  asks for the schema, including deprecated fields and enum values. Where
  supported, it also requests OneOf flags, scalar specification URLs,
  repeatable directives and deprecated inputs. Read warnings about missing
  metadata. Introspection cannot recover arbitrary applied directives.
- The CLI keeps only `data.__schema` and checks it with the local validator.
  It omits server messages from errors and refuses to save a snapshot that
  contains a supplied header value. A schema can still reveal private types
  and descriptions. Review it before sharing or committing it.
- Use a new `.json` path or an existing introspection snapshot. The CLI
  refuses unrelated files and symlinks. It stages a validated snapshot
  beside the output and renames it into place. Identical output is left
  untouched.

Exit code 64 indicates invalid arguments or missing credentials. Exit code 1
indicates a request, schema or file error. HTTP failures, GraphQL errors
including partial results, timeouts and invalid schemas leave the previous
snapshot in place. If the server disables introspection, ask the API owner
for a snapshot or SDL.
