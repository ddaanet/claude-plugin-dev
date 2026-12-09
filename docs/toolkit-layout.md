# Toolkit layout

What each file under `plugin-dev/` is for, one bullet per shipped file. Read it
before adding, moving or editing a shipped file; `tests/doc-sync-test.sh` fails
when a bullet and the tree disagree.

- `plugin-dev/release.just` — the recipes imported into consumer plugins'
  justfiles: `release`, `resume-release`, `check-version`, `check-refs`,
  `check-size`, `check-frontmatter`, `check-modes`, `update-plugin-dev`,
  `dogfood`. Thin wrappers over the scripts beside it; not run from this repo
  directly.
- `plugin-dev/release.sh` — the release flow itself. Validates state, bumps
  `.claude-plugin/plugin.json` (under `PLUGIN_DEV_PLUGIN_ROOT`, the plugin's
  directory relative to the repo root, default `.`), commits, tags, pushes,
  creates the GitHub release, and bumps the marketplace entry. `--resume` probes
  what already landed and does only what is missing. Holds the argument parsing
  and the step sequence; the steps live in seven sibling files it sources from
  its own directory, sharing its shell, `set` line and globals:
  - `plugin-dev/release-preflight.sh` — the checks every run makes before any
    side effect: clean tree and its exemptions, push route, `MARKETPLACE_DIR`.
  - `plugin-dev/release-tags.sh` — release-history reads, and the release
    preflight that decides what version this run publishes.
  - `plugin-dev/release-resume.sh` — the resume preflight: what a `--resume` run
    probes and decides before finishing a partial release.
  - `plugin-dev/release-manifests.sh` — the extra manifests `release.manifests`
    lists: the check that refuses before any side effect, and the write that
    bumps them with `plugin.json`.
  - `plugin-dev/release-dist.sh` — the dist opt-in and pre-flight, the build
    step that makes the dist commit, and the push of the dist branch and its
    tag.
  - `plugin-dev/release-publish.sh` — the version commit and tag, each push but
    the dist branch's, and the GitHub release.
  - `plugin-dev/release-marketplace.sh` — bumping or creating the plugin's
    marketplace entry, then committing and pushing it.
- `plugin-dev/check-version.sh` — `plugin.json` against its `marketplace.json`
  entry. Runs as `release`'s pre-flight, so a release refuses to start atop an
  unfinished prior one.
- `plugin-dev/update.sh` — pulls a newer toolkit version into a consumer. Reads
  the vendored version from the manifest, or its `VERSION` file for a pre-0.21.0
  copy. Resolves the newest `dist-` tag when given no ref, refuses any ref
  outside the dist lineage, and prints the migration notes for every version the
  pull crossed.
- `plugin-dev/dist.sh` — the dist branch's one script. Reads the `dist.include`
  allowlist at a consumer's root, its paths relative to the plugin directory
  `PLUGIN_DEV_PLUGIN_ROOT` names, and builds, checks, validates and commits the
  tree holding only the listed paths; `release.sh` publishes it as the `dist`
  branch and `dogfood.sh sync` copies the same set; `paths` takes an optional
  second directory, where the listed paths must exist, for a build's copy. Not
  opted in, it does nothing. With a root justfile whose `build` recipe is
  public, `tree` runs it in a copy of the commit and builds the tree from the
  commit's entries with the build's changes over them; it sources
  `dist-build.sh` beside it for that. Its build runs `check-refs.sh --tree` on
  the tree it built. `validate`, given the source commit, accepts the warnings
  that commit's `dist.validate-allow` lists, reading the report with `jq`.
- `plugin-dev/dist-validate.sh` — sourced by `dist.sh` for its `validate`
  subcommand, from its own directory, never run on its own: the extraction of
  the tree, `claude plugin validate --strict` over it, and the
  `dist.validate-allow` reading.
- `plugin-dev/check-refs.sh` — refuses broken Markdown references: a link, image
  or reference definition whose relative target is missing (outside the exempt
  prefixes, `docs/changelog/` unless a root `refs.exempt` names others; root
  `plans/` is never read), and, given a `dist.include` or `--shipped`, one from
  a shipped file to an unshipped one. Reads every Markdown file on disk git does
  not ignore, skipping `plugin-dev/` (unless `PLUGIN_DEV_SOURCE` is set, as this
  repo's `justfile` sets it), root `plans/` and submodules; with a `build`
  recipe, the `dist.include` paths are taken from a copy built through
  `dist-build.sh`, which it sources. This repo's `precommit` runs it with
  `--shipped plugin-dev`; consumers wire `precommit: check-refs`. Executable on
  disk, which `tests/dist-tree-test.sh` pins. Its two awk programs, the Markdown
  reader and the existence test over the git listing, live in
  `plugin-dev/check-refs-parse.sh`, which it sources from its own directory.
- `plugin-dev/check-size.sh` — refuses a file over the size cap: 20000 bytes as
  `wc -c` counts them, 10000 for a `SKILL.md` at any depth. Reads every file on
  disk git does not ignore, skipping `plugin-dev/` (unless `PLUGIN_DEV_SOURCE`
  is set), root `plans/`, lock files, files marked `linguist-generated`,
  binaries, symlinks and submodules, plus whatever a root `size.exempt` lists,
  one entry and its reason per line. Uncached; consumers wire
  `precommit: check-refs check-size`. Executable on disk, which
  `tests/dist-tree-test.sh` pins.
- `plugin-dev/check-frontmatter.sh` — refuses a skill, agent or command whose
  frontmatter is missing, not YAML, or breaks the toolkit's field rules. Reads
  `skills/*/SKILL.md` and `agents/` and `commands/` `.md` files git does not
  ignore, from disk. Python is embedded and run as `python3 -I`, under
  `.venv/bin/python3` of the git top level, else the `python3` on PATH; PyYAML
  must import in one of them, else it names the remedy. Uncached; consumers wire
  `precommit: check-refs check-size check-frontmatter`. Executable on disk,
  which `tests/dist-tree-test.sh` pins. This repo has no skills, so its
  `precommit` does not run it.
- `plugin-dev/check-modes.sh` — refuses a script that starts with `#!` and lacks
  the execute bit. Checks the directory it lives in, the vendored copy in a
  consumer and the source tree here, from anywhere in the work tree and with no
  arguments. Reads the files git does not ignore from disk and tests each with
  `[ -x ]`, so a file flipped to 644 by a consumer commit after vendoring is
  caught. Uncached; consumers wire
  `precommit: check-refs check-size check-frontmatter check-modes`. Executable
  on disk, which `tests/dist-tree-test.sh` pins by the same rule over every
  shipped file.
- `plugin-dev/exempt-list.sh` — sourced by `check-size.sh` and `check-refs.sh`
  from their own directory, executable like every shipped file that starts with
  `#!`: the one reader of `size.exempt` and `refs.exempt`, and the scope rule
  both apply (`plugin-dev/` and root `plans/` as whole leading components, with
  `plugin-dev/` kept in scope when `PLUGIN_DEV_SOURCE` is non-empty).
  `dist.sh`'s `dist.include` reader stays its own.
- `plugin-dev/dist-build.sh` — sourced by `dogfood-sync.sh` for
  `dogfood.sh sync`, by `dist.sh tree` and by `check-refs.sh`, from their own
  directory, executable like every shipped file that starts with `#!`. Holds
  `list_ignored`, which lists the git-ignored paths of the repo and its
  initialised submodules for the copy's exclude list, and reads the `$work`
  scratch directory its caller sets; `dist_source_excludes`, which writes the
  rsync excludes of a source tree; `dist_copy_worktree`, which copies a working
  tree minus ignored paths for a build to run in; and `dist_has_build` and
  `dist_run_build`, which tell whether a directory's own justfile has a public
  `build` recipe and run it there, with the caller's message prefix in
  `dist_prefix`. `pre-tool` and `session-start` never load it.
- `plugin-dev/plugin-root.sh` — sourced by `dist.sh`, `dogfood.sh` (for `sync`)
  and `release.sh` from their own directory, executable like every shipped file
  that starts with `#!`. Holds `plugin_root_sub`, the one reading of
  `PLUGIN_DEV_PLUGIN_ROOT`: it sets `sub` to the plugin's directory relative to
  the repo root, empty for the root itself.
- `plugin-dev/dogfood.sh` — the dogfood launcher's script, with three
  subcommands. `sync` mirrors the plugin tree (the directory
  `PLUGIN_DEV_PLUGIN_ROOT` names, default the repo root), minus git-ignored
  paths and every `.git`, into `dist/plugin/`, the copy the session loads, built
  in a scratch copy first when the plugin has a `dist.include` and a `build`
  recipe; `pre-tool` is the `PreToolUse(Write|Edit|NotebookEdit)` hook that
  refuses agent edits into that copy and names the source path; `session-start`
  is the `SessionStart` hook that warns when the session does not load the copy,
  no directory is there to load, or `jq` is missing. `sync` finds the repo root
  from the script's own location; the two hooks, run from the plugin, find it
  from `CLAUDE_PROJECT_DIR` and stay silent where it holds no
  `.claude-plugin/plugin.json`. None reads a hook payload's `cwd`.
- `plugin-dev/dogfood-sync.sh` — sourced by `dogfood.sh` for its `sync` mode,
  from its own directory, never run on its own: the copy, its allowlist filter
  rules and the refusals that precede it.
- `plugin-dev/bin/claude` — the dogfood shim, a `claude` that the consumer's
  `.envrc` puts first on PATH as `PATH_add plugin-dev/bin`. Never syncs: it
  execs the next `claude` on PATH with its arguments unchanged and
  `CLAUDE_CODE_PLUGIN_DIRS` set to `dist/plugin/`, the copy only `just dogfood`
  writes, and the copy's `bin/` appended to PATH after the user's entries, both
  whether or not that copy exists yet. It never warns about a missing copy:
  `session-start` does.
- `plugin-dev/version-guard.sh` — `PreToolUse(Write|Edit)` hook that fires
  inside consumer plugins to refuse agent edits to
  `.claude-plugin/plugin.json`'s `.version`.
- `plugin-dev/.claude-plugin/plugin.json` — the manifest that makes the shipped
  tree, and so each `dist-vX.Y.Z` tag, the `plugin-rig` Claude Code plugin. Its
  `version` is the toolkit's. The release scripts read only the consumer's root
  manifest, so the vendored copy is inert to them.
- `plugin-dev/hooks/hooks.json` — the plugin's hooks: version-guard on
  `PreToolUse(Write|Edit)`, `dogfood.sh pre-tool` on
  `PreToolUse(Write|Edit|NotebookEdit)` and `dogfood.sh session-start` on
  `SessionStart`, each command quoting `"${CLAUDE_PLUGIN_ROOT}"`.
- `plugin-dev/install.sh` — one-shot: vendors this toolkit into a consumer
  plugin via `git subtree add` and wires the `release.just` import into the
  consumer's `justfile`. It leaves `.claude/settings.json` alone: the hooks ship
  in `hooks/hooks.json`.
- `plugin-dev/gates.just` — opt-in, never imported by `release.just`: a private
  `plugin_dev_gate_prolog` variable a consumer interpolates as the shebang of a
  gate recipe. It defines `sentinel-guard`, `check-sentinel`, `record-sentinel`
  and `gate-inputs-hash`, which skip a gate while the hash of its declared
  inputs is unchanged. Its tool-version list is the consumer's exported
  `PLUGIN_DEV_GATE_TOOLS`; it defines no other variable, so it imports beside
  `release.just` without a name clash.
- `plugin-dev/run-bats.sh` — the quiet bats runner, opt-in and independent of
  the sentinels: failures and a pass, fail and skip count in place of the TAP
  stream. Executable on disk, which `tests/dist-tree-test.sh` pins.
- `plugin-dev/README.md` — the consumer-facing manual, shipped in the dist tree.
  The place a plugin maintainer reads; keep it in step with the scripts above.
  Its chapters live in the `manual` directory, which holds user documentation
  and ships; `docs/` holds design and never does, and the README reaches it by
  one absolute URL at most.
- `plugin-dev/manual/dist-branch.md` — the manual's dist-branch chapter: how a
  plugin opts in with `dist.include`, and what each check refuses or warns
  about. Split out of `plugin-dev/README.md`, which keeps a stub section
  pointing here, so the manual stays under the size cap.
- `plugin-dev/manual/dogfood.md` — the manual's dogfooding chapter: setup of the
  shim and the copy, launching, promoting changes, and the two dogfood hooks.
  `plugin-dev/README.md` keeps a stub section pointing here.
- `plugin-dev/manual/gates.md` — the manual's gate-sentinel chapter: the prolog,
  how to choose the input pathspecs so a cached pass stays true, the
  tool-version list and the quiet runner. `plugin-dev/README.md` keeps a stub
  section pointing here.
- `plugin-dev/manual/check-refs.md` — the manual's reference-check chapter: what
  a broken reference is, the wiring, the exempt list, the shipped-file rule
  under `dist.include` and the report. `plugin-dev/README.md` keeps a stub
  section pointing here.
- `plugin-dev/manual/size-check.md` — the manual's size-check chapter: the byte
  metric and the two caps, wiring `check-size` uncached, the scope skips in
  order, the `size.exempt` format and refusals, and the report.
  `plugin-dev/README.md` keeps a stub section pointing here.
- `plugin-dev/manual/frontmatter-check.md` — the manual's frontmatter-check
  chapter: what is read, each refusal, what is not refused, the wiring and the
  PyYAML setup. `plugin-dev/README.md` keeps a stub section pointing here.
- `plugin-dev/manual/release-manifests.md` — the manual's extra-manifests
  chapter: the `release.manifests` format, what the release refuses before any
  side effect, and the resume refusal. `plugin-dev/README.md` keeps a stub
  section pointing here.
- `plugin-dev/migrations/vX.Y.Z.md` — optional per-release note for a step a
  consumer must take by hand. Printed by `update.sh` for the crossed range;
  `tests/dist-tree-test.sh` allows this path and no other under `migrations/`.
