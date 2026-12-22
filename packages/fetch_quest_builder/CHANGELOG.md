## 0.0.2

- Generate Dart with Fetch Quest 0.0.7. Generated libraries use sorted imports, explicit non-null reads and Dart 3.14 constructors.
- Serialize generated enums with `toJson()` and preserve their GraphQL wire names, including unknown values in preserve mode.
- Refresh the example and verify that the CLI and builder generate identical libraries on both supported build APIs.

## 0.0.1

- Generate one typed GraphQL library for each `*.fetch_quest.yaml` manifest using the Fetch Quest compiler.
- Track schemas, operation globs, shared fragments and scalar mappings in incremental builds and watch sessions.
- Support `build` 4.0.11 and 5.x. Include an offline example and CLI parity checks.
