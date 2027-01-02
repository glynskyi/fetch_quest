# Fetch Quest for Claude Code and Codex

Ask your agent to try validation, set up a first query or switch one operation while keeping the existing client. The [skill](../skills/fetch-quest/SKILL.md) contains instructions and examples. Installing it adds no Dart packages, hooks, background services or credentials.

**Fetch Quest 1.0.** The examples target core 1.0.1 and builder 1.0.0. The agent checks the versions in your app. Installing a skill never changes the app's dependency constraints.

## Install in one project

Start from a Fetch Quest source checkout containing this guide, or an unpacked skill bundle with `tool/` and `skills/` side by side. From its root run one command with the path to **your existing Flutter project**. The installer uses only the Dart SDK bundled with Flutter.

```sh
dart tool/install_skill.dart both /path/to/your_app
```

Use `codex` or `claude` instead of `both` for one tool. To install for all your projects, select personal scope explicitly, for example `dart tool/install_skill.dart codex --user`. Pick one scope per agent to avoid duplicate entries. No `flutter pub get` is needed for installation.

| Agent | Project path | Personal path | Invoke in chat |
| --- | --- | --- | --- |
| [Codex](https://developers.openai.com/codex/skills/) | `.agents/skills/fetch-quest/` | `~/.agents/skills/fetch-quest/` | `$fetch-quest` |
| [Claude Code](https://code.claude.com/docs/en/skills) | `.claude/skills/fetch-quest/` | `~/.claude/skills/fetch-quest/` | `/fetch-quest` |

For manual installation, copy the complete [fetch-quest folder](../skills/fetch-quest) into the tool's `skills/` directory. Keep both reference files beside `SKILL.md` in their `references/` subdirectory. A project install creates files in the consumer repository. Review them before sharing with teammates.

## First use

Open a fresh session in your application and type the invocation in the table. Confirm that `fetch-quest` appears. If it is missing, check the project root and the exact casing of `SKILL.md`. A nested `fetch-quest/fetch-quest/` directory will prevent normal discovery. Check project trust and the agent's setting sources.

Paste one of these prompts into the appropriate tool. Swap the invocation for the other tool as needed.

**Try it without switching clients**

> $fetch-quest Review my existing GraphQL setup without modifying files. Identify the owning package, SDK and dependencies, each schema and its operations. Show the smallest validation-only change and the first command I can run.

**Install in a new app**

> /fetch-quest Set up the first query in this Flutter package. Use a local Books example if the project has no schema. Generate a typed alias, run it offline and show the Dart result. Add a check for stale output. Keep the CLI workflow unless this app already uses a compatible builder.

**Configure continuous generation**

> $fetch-quest Add a manifest for the catalog API, retaining the existing build targets and scalar codecs. Check that CLI and build_runner produce identical files and that CI catches a valid but stale query. Show me the command for watch mode.

**Move one operation**

> /fetch-quest Migrate the book preview behind the existing repository. Keep the current GraphQL client, document and cache policy. Compare the variables, partial data and errors in mocks. Leave mutations alone and prove that switching back restores the original behavior.

A good result names the package versions, lists changed files and shows the commands actually run. For a migration it also explains which policies still need a decision. See the [setup](../skills/fetch-quest/references/setup.md) and [migration](../skills/fetch-quest/references/migrate.md) references to follow the same steps by hand.

## Update or remove

Reinstalling identical files is safe. The installer stops if a required file differs, a destination is a link or the existing installation is incomplete. To upgrade, compare the directories and move your old `fetch-quest` folder aside before installing again. Keep local additions until you have merged them. To uninstall, remove only that agent's `fetch-quest` folder after reviewing any edits. Leave dependencies and generated clients in place unless you also intend to reverse the application migration.
