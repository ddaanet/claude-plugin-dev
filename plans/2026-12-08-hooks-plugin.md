# Plan: the toolkit's hooks ship as a Claude Code plugin

2026-12-08. Settled in TODO.md: the hooks move from install.sh's
`.claude/settings.json` wiring into a plugin rooted at `plugin-dev/`, so the
`dist-vX.Y.Z` tag is both the vendored subtree and the plugin. "Settled" lists
what TODO.md fixed; "Decided" what my human partner settled on review; "Tasks"
is the order of the work. Breaking release: 0.21.0, carrying 5542c15..ad2ad02
with it.

## Why

install.sh writes three hook entries and a `denyWrite` entry into each
consumer's `.claude/settings.json`. That makes the hooks a per-repo artifact a
consumer has to re-wire when a hook command changes (the requoting in 0.20.0
needed `legacy_hook_cmd` and an in-place rewrite), and it is the half of
install.sh that needs jq, a JSON-object preflight and four
`shellcheck disable=SC2016` lines. A plugin ships the hook commands with the
scripts, and one install covers every consumer.

## Settled

1. **The plugin root is `plugin-dev/`.** `plugin-dev/.claude-plugin/plugin.json`
   and `plugin-dev/hooks/hooks.json` are shipped files; the dist tag is
   installable as is.
2. **hooks.json carries the three hooks install.sh wires today**, with the same
   events and matchers: version-guard on `PreToolUse` `Write|Edit`, dogfood
   `pre-tool` on `PreToolUse` `Write|Edit|NotebookEdit`, dogfood `session-start`
   on `SessionStart`. Commands are
   `bash "${CLAUDE_PLUGIN_ROOT}/<script>" [mode]`, the variable double-quoted
   inside the command string for the reason install.sh quotes
   `CLAUDE_PROJECT_DIR`.
3. **The dogfood hooks find the consumer from `CLAUDE_PROJECT_DIR`, behind the
   manifest check.** Run from the plugin cache, the script's own location no
   longer names the consumer. With no `.claude-plugin/plugin.json` under the
   project root, both hook modes exit 0 with empty stdout. version-guard already
   works this way.
4. **install.sh stops touching `.claude/settings.json`**: step 3 goes whole, the
   jq preflight and the not-an-object preflight with it, and the `./plugin-dev`
   `denyWrite` entry is no longer added.
5. **Breaking**: a migration note, a marketplace entry proposed to
   claude-plugins, and design.md's "one install.sh bootstraps and wires"
   retired.

## Decided with my human partner

1. **The plugin is named `plugin-rig`.** `plugin-dev` collides with Anthropic's
   installed plugin of that name, and the name must not say "claude": consumers
   also target Codex, Vibe and agy. The vendored directory stays `plugin-dev/`;
   renaming the subtree prefix would be a release of its own.
2. **Project scope.** The plugin makes sense only in a repo that vendors the
   toolkit, so each consumer enables it with
   `claude plugin install plugin-rig@ddaanet --scope project`, which writes
   `enabledPlugins` into its `.claude/settings.json` (Claude Code's edit, not
   install.sh's). install.sh prints that command among its setup steps. Being
   enabled only where vendored, the hooks need no check past the manifest.
3. **This repo releases through the toolkit first.** The second TODO item
   (`release.just` releasing this repo, `scripts/self-release.sh` retired) is
   its own plan and lands before this release, so 0.21.0 is the first release
   `release.just` cuts and its `bump_marketplace` maintains the marketplace
   entry's ref and version. `plugin-dev/.claude-plugin/plugin.json` carries
   `version`; `plugin-dev/VERSION` retires in that plan
   (`plans/2026-12-08-self-release-via-release-just.md`).

Dropped: `plugin-dev/bin/claude` landing on PATH through the plugin's `bin/`.
The shim takes itself off PATH and delegates, and no session runs it.

Accepted without a question: the hooks run the installed plugin's version while
`just` recipes run the vendored subtree's. The hook modes read only the payload
and the project tree, never a vendored script, so the two versions do not have
to agree.

## Contract

- `hooks.json` parses, lists exactly the three hooks of Settled 2, and every
  command quotes `"${CLAUDE_PLUGIN_ROOT}"`. A suite asserts all three.
- `dogfood.sh pre-tool` and `session-start`, run from a copy outside the fixture
  repo with `CLAUDE_PROJECT_DIR` naming it, give the verdicts they give today
  run from inside it. The project root is resolved physically (`cd -P`), so the
  copy path matches the shim's spelling. Unset `CLAUDE_PROJECT_DIR` falls back
  to `$PWD`, as version-guard does.
- With no manifest, both modes exit 0 with empty stdout, including when jq is
  missing: `session-start`'s jq warning fires only in a repo the hook acts in.
- `dogfood.sh sync` keeps finding the root from its own location: it runs from
  the vendored copy through `just dogfood`, where that is right.
- install.sh leaves `.claude/settings.json` byte-identical, present or absent,
  and needs no jq on PATH unless something else in it does (line 191 validates
  the manifest with jq: it stays, behind its own check if the preflight goes).
- A consumer's vendored `plugin-dev/.claude-plugin/plugin.json` is inert to the
  release scripts. Task 1 greps the ten scripts that read `plugin.json` and
  confirms each reads the root manifest only.

## Tasks

One commit each, reviewed as it lands. 1 and 2 are independent; 3 depends on
neither; 4 follows 1 to 3; 5 and 6 follow 4.

1. **Plugin skeleton.** Add `plugin-dev/.claude-plugin/plugin.json` (name
   `plugin-rig`, `version` 0.20.0, matching the latest tag) and
   `plugin-dev/hooks/hooks.json`; add both to `tests/dist-tree-test.sh`'s list
   and to `docs/toolkit-layout.md`; a new `tests/hooks-json-test.sh` for the
   hooks.json contract. Confirm the root-manifest-only reads, and rewrite
   CLAUDE.md's "Don't add a `.claude-plugin/plugin.json` here" non-goal for the
   shipped one. Live check:
   `claude --plugin-dir /Users/david/code/claude-plugin-dev/plugin-dev` in a
   scratch consumer, an agent edit to `.version` denied once, not twice.
2. **dogfood hook modes root at `CLAUDE_PROJECT_DIR`.** A `project_dir` beside
   `root_dir`; `pre_tool` and `session_start` switch to it and gain the early
   exit. The header comment's "never from CLAUDE_PROJECT_DIR (a resumed session
   can carry a foreign one)" is the reasoning this reverses: the design doc
   states why it now stands the other way. Hook tests move to running the script
   from outside the fixture; a red first, from the current script, on a fixture
   that only passes when the root comes from the variable.
3. **install.sh drops the settings half.** Step 3, its preflights, `add_hook`,
   `deny_plugin_dev`, `settings_cmds`, the four quoted command variables and
   their `SC2016` disables go, with every caller and the closing step's
   `git add … .claude/settings.json`. `tests/install-settings-test.sh`,
   `install-sandbox-test.sh` and `install-legacy-test.sh` go whole unless a
   scenario in them tests something other than the wiring, which then moves to
   `install-vendor-test.sh`; one assertion that settings.json is untouched joins
   it. The CLAUDE.md convention about single-quoted `${CLAUDE_PROJECT_DIR}` in
   install.sh is rewritten for hooks.json. Uses `craft:removing-cleanly`.
4. **Docs.** design.md: the "one install.sh bootstraps and wires" decision and
   its `denyWrite` sibling replaced by "the hooks ship as a plugin rooted at the
   shipped tree", the version-guard limitation ("fires only in consumers that
   ran install.sh") rewritten for the plugin. References: `distribution`,
   `version-guard`, `dogfood`, `limitations`. `plugin-dev/manual/dogfood.md`,
   both READMEs' install and update sections (`tests/doc-sync-test.sh` holds
   them together), `docs/toolkit-layout.md`. Dispatched: more than three files.
5. **Migration note** `plugin-dev/migrations/v0.21.0.md`, opening
   `# Migrating to 0.21.0 (breaking)`. Steps, in this order so no session fires
   a hook twice: remove the wiring from `.claude/settings.json` with a verbatim
   jq command that deletes the three commands, the legacy spelling and the
   `./plugin-dev` `denyWrite` entry, and drops a hook group or event left empty;
   `claude plugin install plugin-rig@ddaanet --scope project`; commit. The check
   it ends on: `/hooks` lists each of the three once, under the plugin.
6. **Marketplace entry.** A draft of the claude-plugins `plugin-rig` entry (url
   source, https, ref in the shape `bump_marketplace` maintains) written to a
   file in `plans/`; written into `/Users/david/code/claude-plugins` only after
   my human partner approves that write.

Then the release, through `edify:release`, cut by `release.just` once the
self-release plan has landed. The consumer moves stay the third TODO item, which
now also applies this note.
