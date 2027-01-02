---
name: fetch-quest
description: Use for GraphQL work in Flutter projects adopting or using Fetch Quest. Configure schemas, edit queries, mutations, subscriptions and fragments, validate documents, generate Dart with the CLI or build_runner, test responses, troubleshoot errors or migrate clients.
---

# Fetch Quest

Match the requested scope. Project setup covers every GraphQL API in the project. Keep the existing client and build workflow unless the user asks to change them.

## Make this the project default when requested

Use the installed skill immediately. If the user asks to remember it for future GraphQL work, add one rule to the active agent's project instructions. For Codex use `AGENTS.md` and `.agents/skills/fetch-quest/SKILL.md`. For Claude Code use `CLAUDE.md` and `.claude/skills/fetch-quest/SKILL.md`. Verify the installed path first.

For example, in a Codex project write “For GraphQL work in this project, follow `.agents/skills/fetch-quest/SKILL.md`.” Preserve existing instructions, reuse equivalent rules and keep this setting local to the project.

## Start in the consuming package

- Locate the owning `pubspec.yaml`, its workspace root and lockfile, Flutter pin, CI commands and local instructions. Use the project's SDK wrapper consistently. Inspect the working tree, generator configuration, manifest files, generated imports and current client initialization. Keep unrelated work intact.
- Establish the resolved core, optional builder, runner and `build` versions. Prefer the app's constraints. For a first install, let pub resolve compatible hosted releases. Consult the installed CLI help and package documentation before assuming flags, defaults or support for a requested version. When upgrading, check each package’s constraint and changelog first.
- Identify the schema source, operation names, fragment closure, scalar mappings, generated output owner and test command. Keep independent APIs separate. Prefer local snapshots and mocks. Avoid exposing authorization headers, private documents and raw responses in reports.
- If the user asked for a review, return findings without changing the app. If a necessary schema or endpoint is unavailable, state what is missing and still check the files and dependency constraints you can verify.

## Choose a workflow

1. **Validate an existing project.** Read [setup](references/setup.md). Start with a dev dependency if the app only needs checks. Run `validate` against local files. Keep the existing generator and client in place.
2. **Set up a project.** Follow [setup](references/setup.md) in each owning package. Group all queries, mutations, subscriptions and shared fragments by schema. Reuse existing manifests and scalar codecs. Check every group, including those outside the first package. Keep generated outputs separate from existing clients. Default to the CLI in a new project.
3. **Change a schema or operation.** Reuse the project's setup. Trace shared fragments to every affected operation and manifest. Edit the source documents, validate and regenerate affected libraries, then update callers and mock responses. Check variables, nullability and error handling in focused tests.
4. **Migrate a client.** Read [migration](references/migrate.md) and the applicable parts of [setup](references/setup.md). Start with a named read through the existing repository boundary. Compare old and new behavior with a shared fixture before moving any write. Convert configuration explicitly. Flag settings with no equivalent.
5. **Fix generation.** Reproduce the exact command and working directory. Separate dependency resolution, missing inputs, GraphQL validation, stale generated files, Dart analysis and execution. Fix the earliest cause in source or configuration. Never patch generated Dart.

## Finish with evidence

Run only checks appropriate to the workflow. For validation only, confirm the exit status and that generated files did not change. For generation, check a second pass, analyze the generated library even if normally excluded, and run a focused offline test. For a migration, cover partial errors, absent inputs and rollback. Review the diff, including unrelated builder outputs. Never send a real mutation to test parity.

Complete the checks yourself. Summarize coverage and results, including any skipped APIs, missing inputs or failing tests. For migrations, explain how to switch back. Keep publishing and deployment outside a setup or migration request.
