# Fetch Quest for Claude Code and Codex

Open your Flutter project in either agent and paste the [README prompt](../README.md#fetch-quest). It asks the agent to install the skill in this project, use it for future GraphQL tasks and verify every schema and operation with your existing client and build workflow.

## Project setup

1. Review the latest [fetch-quest folder on main](https://github.com/glynskyi/fetch_quest/tree/main/skills/fetch-quest). Install the whole folder, including `agents/` and `references/`, in the active agent's project path below. Preserve local edits on updates. The app does not need a repository clone.
2. Read the installed `SKILL.md` in the current session. For the README prompt, record the GraphQL rule once in the project's `AGENTS.md` for Codex or `CLAUDE.md` for Claude Code. Point to the installed file. Keep existing project instructions intact.
3. Use the project's SDK and compatible hosted packages. Validate, generate, analyze and test each API with mocks. Identify missing inputs and finish the other checks. Switching production clients is a separate task.

The link follows `main` when you install. The skill stays local until you update it. Its version is independent of the app's package constraints.

| Agent | Project path | Personal path | Invoke in chat |
| --- | --- | --- | --- |
| [Codex](https://developers.openai.com/codex/skills/) | `.agents/skills/fetch-quest/` | `~/.agents/skills/fetch-quest/` | `$fetch-quest` |
| [Claude Code](https://code.claude.com/docs/en/skills) | `.claude/skills/fetch-quest/` | `~/.claude/skills/fetch-quest/` | `/fetch-quest` |

## Install the skill manually

If you already have the Fetch Quest source, you can install the skill for both tools with one command. From your app's root, substitute the path to the downloaded source. The installer only copies the skill files. It leaves project instructions and dependencies unchanged.

```sh
dart /path/to/fetch_quest/tool/install_skill.dart both .
```

Use `codex` or `claude` for one tool. For a personal installation across projects, replace `.` with `--user`. Pick one scope per agent to avoid duplicate entries. No `flutter pub get` is needed for installation.

## After installation

You can ask the agent to read the installed file immediately. To check discovery in a fresh session, type the invocation in the table. If the skill is missing, check the project root and the exact casing of `SKILL.md`. A nested `fetch-quest/fetch-quest/` directory will prevent normal discovery. Check project trust and the agent's setting sources.

Paste one of these prompts into the appropriate tool. Swap the invocation for the other tool as needed.

**Try it without switching clients**

> $fetch-quest Review my existing GraphQL setup without modifying files. Identify each schema and its operations. Run the available validation checks and flag any missing inputs.

**Update a shared fragment**

> /fetch-quest Add the author’s name to the BookCard fragment. Find every operation that uses it, regenerate the affected models and update the preview screen and its offline tests.

**Configure continuous generation**

> $fetch-quest Add a manifest for the catalog API, retaining the existing build targets and scalar codecs. Check that CLI and build_runner produce identical files and that CI catches a valid but stale query.

**Move one operation**

> /fetch-quest Migrate the book preview behind the existing repository. Keep the current GraphQL client, document and cache policy. Compare the variables, partial data and errors in mocks. Leave mutations alone and prove that switching back restores the original behavior.

A good result summarizes coverage, tests and any unresolved inputs. For a migration it also explains which policies still need a decision. See the [setup](../skills/fetch-quest/references/setup.md) and [migration](../skills/fetch-quest/references/migrate.md) references to follow the same steps by hand.

## Update or remove

Reinstalling identical files is safe. The installer stops if a required file differs, a destination is a link or the existing installation is incomplete. To upgrade, compare the directories and move your old `fetch-quest` folder aside before installing again. Keep local additions until you have merged them. To uninstall, remove only that agent's `fetch-quest` folder and any project rule pointing to it after reviewing your edits. Leave dependencies and generated clients in place unless you also intend to reverse the application migration.
