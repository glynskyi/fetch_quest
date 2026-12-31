---
name: fetch-quest
description: Set up Fetch Quest in a Flutter app, validate GraphQL documents, configure the Dart CLI or build_runner, troubleshoot generation, or migrate one operation from graphql_codegen, graphql_flutter, Ferry or a raw client. Use when adopting or working with fetch_quest.
---

# Fetch Quest

Choose the smallest change that satisfies the request. Validation, code generation and switching a running screen are separate decisions.

## Start in the consuming package

- Locate the owning `pubspec.yaml`, its workspace root and lockfile, Flutter pin, CI commands and local instructions. Use the project's SDK wrapper consistently. Inspect the working tree, generator configuration, manifest files, generated imports and current client initialization. Keep unrelated work intact.
- Establish the resolved core, optional builder, runner and `build` versions. Prefer the app's constraints. For a first install, let pub resolve compatible hosted releases. Consult the installed CLI help and package documentation before assuming flags, defaults or support for a requested version. When upgrading, check each package’s constraint and changelog first.
- Identify the schema source, operation names, fragment closure, scalar mappings, generated output owner and test command. Keep independent APIs separate. Prefer local snapshots and mocks. Avoid exposing authorization headers, private documents and raw responses in reports.
- If the user asked for a review, return findings without changing the app. If a necessary schema or endpoint is unavailable, state what is missing and still check the files and dependency constraints you can verify.

## Choose a workflow

1. **Validate an existing project.** Read [setup](references/setup.md). Start with a dev dependency if the app only needs checks. Run `validate` against local files. Keep the existing generator and client in place.
2. **First installation or configuration.** Follow [setup](references/setup.md) for a regular dependency, offline typed read, one manifest, optional watch mode, custom scalars and CI. Default to the CLI for a new project unless the user wants continuous generation or the project already uses a compatible builder.
3. **Migrate a client.** Read [migration](references/migrate.md) and the applicable parts of [setup](references/setup.md). Start with a named read through the existing repository boundary. Compare old and new behavior with a shared fixture before moving any write. Convert configuration explicitly. Flag settings with no equivalent.
4. **Fix generation.** Reproduce the exact command and working directory. Separate dependency resolution, missing inputs, GraphQL validation, stale generated files, Dart analysis and execution. Fix the earliest cause in source or configuration. Never patch generated Dart.

## Finish with evidence

Run only checks appropriate to the workflow. For validation only, confirm the exit status and that generated files did not change. For generation, check a second pass, analyze the generated library even if normally excluded, and run a focused offline test. For a migration, cover partial errors, absent inputs and rollback. Review the diff, including unrelated builder outputs. Never send a real mutation to test parity.

Report the resolved versions, changed files, commands and observed results. State which policies or call sites still need manual work and how to switch back. Distinguish tests run from suggested follow-ups. Keep publishing and deployment outside a setup or migration request.
