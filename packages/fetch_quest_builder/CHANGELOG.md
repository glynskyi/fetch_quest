## 0.0.4

- Use Fetch Quest 0.0.10 for shared manifest loading and generation. The matching CLI identifies a missing file, the first differing line or a line-ending mismatch.
- Verify that both read-only checks detect an older generated library even when the schema and operations are unchanged. Test that a normal build restores the current output on build 4 and 5.

## 0.0.3

- Generate Dart with Fetch Quest 0.0.8. Conditional `__typename` selections use a separate discriminator when needed. Generated models validate GraphQL `Int` and `Float` values in inputs and responses.
- Check alias edits and restores with both build_runner and the CLI on build 4 and 5. The read-only checks detect stale output and leave it unchanged.

## 0.0.2

- Generate Dart with Fetch Quest 0.0.7. Generated libraries use sorted imports, explicit non-null reads and Dart 3.14 constructors.
- Serialize generated enums with `toJson()` and preserve their GraphQL wire names, including unknown values in preserve mode.
- Refresh the example and verify that the CLI and builder generate identical libraries on both supported build APIs.

## 0.0.1

- Generate one typed GraphQL library for each `*.fetch_quest.yaml` manifest using the Fetch Quest compiler.
- Track schemas, operation globs, shared fragments and scalar mappings in incremental builds and watch sessions.
- Support `build` 4.0.11 and 5.x. Include an offline example and CLI parity checks.
