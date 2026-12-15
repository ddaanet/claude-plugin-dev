# claude-plugin-dev — Design

Living design document. Updated when meaningful design decisions land or get
overturned. It records *why this project has the shape it has*, not a list of
features.

This file is the hub. It carries the motivation, the requirements, and one line
for every design decision and every limitation. The argument behind each line
lives in a node under `references/`, linked from the heading above it. Read the
hub first and open only the node whose decisions you are about to touch — a
whole-document read is neither needed nor intended.

## Motivation

Several Claude Code plugins under the same author (currently `handoff` and
`gitmoji`; eventually more) need the same release infrastructure: a
`just release` recipe that bumps `.claude-plugin/plugin.json`, commits, tags,
pushes, and creates a GitHub release. Each plugin had diverged on small details
(commit message format, interactive vs. non-interactive confirmation, branch
detection), and a real bug landed when an agent edited `plugin.json` directly
during development — caught only when the release recipe failed days later.

Two problems stacked:

1. **Drift.** Three near-identical recipes maintained independently. A fix in
   one didn't propagate.
2. **Missing guardrails.** The release recipe is the canonical version bumper,
   but nothing stopped an agent from manually editing `plugin.json`. The
   fact-of-the-mismatch was only discoverable at release time.

Both problems want the same answer: a single source of truth for release infra,
vendored into each consumer plugin and enforced via a `PreToolUse` hook on
`plugin.json`.

Developing a plugin raises a third problem, in the session doing the work.
Claude Code treats every path under a loaded plugin root as a sensitive file, so
a session that loads the plugin from its own working tree prompts on every agent
edit to it. It also runs whatever is on disk, so a half-edited hook script runs
in the session editing it. Consumers worked around this with hand-copied
launcher shims, which drifted the way the release recipes had.

The toolkit captures: the unified release recipe, the version-guard hook, a
one-shot install script, and a dogfood launcher that loads the plugin under
development from a synced copy. Vendored via `git subtree` so the content is
versioned with each consumer.

## Requirements

- Provide a `release` recipe that handles bump → commit → tag → push → GitHub
  release for any plugin whose manifest is at `.claude-plugin/plugin.json`.
- Provide a `PreToolUse(Write|Edit)` hook that refuses agent edits to
  `.claude-plugin/plugin.json`'s `.version`.
- Provide a one-shot installer that vendors the toolkit and imports its recipes
  into the consumer's `justfile`, and ship the hooks as a plugin.
- Provide a dogfood launcher: a `claude` shim that loads the consumer plugin
  from a copy at `dist/plugin/`, so agent edits to the source meet no
  sensitive-file prompt and a half-edited hook script never runs in the session
  editing it. The copy changes only when promoted by `just dogfood`, and project
  hooks refuse agent edits to it and report a session that does not load it.
- Provide an opt-in `dist` branch holding only the paths a plugin lists, so a
  plugin whose repo root holds a gitlink can still be submitted to the plugin
  directory, and a dogfood copy of the same set.
- Provide opt-in gate sentinels and a quiet bats runner, so a plugin's
  `precommit` can skip itself over an unchanged tree and print a bats run as
  failures and a count, without a plugin that wants neither seeing a change.
- Provide a reference check a plugin's `precommit` runs: it refuses a Markdown
  link whose target is missing, or one leading from a shipped file out of the
  `dist.include` set, and the dist build refuses the second again.
- **Reproducibility:** old consumer-plugin tags must build identically to when
  they were tagged — the toolkit content vendored at the time must be
  retrievable, not subject to drift.
- **Portability:** fresh clones of a consumer plugin must work without any
  contributor-side dotfiles, system config, or central installation. CI must be
  able to run the recipe with no setup. Temporary files name their directory,
  because macOS `mktemp` without a template ignores `TMPDIR`.
- **Fail-fast:** misconfigured invocations (missing manifest, dirty tree,
  version desync) abort with actionable errors before any destructive or slow
  operation.
- **Idempotent install:** re-running `install.sh` with everything already in
  place is a no-op.
- **Self-hosting quality:** the toolkit's own scripts pass the same kind of
  checks (`bash -n`, `shellcheck`) it implicitly recommends for consumers.

## Design decisions

Each bullet states a conclusion. Its argument — the alternatives weighed, what
it costs — is in the node named by the heading. The doc states the decision that
stands with its reason. A decision inverted or retired is deleted, and the
commit body says why; a rejected alternative that makes sense on its own is a
decision and stays. A decision that changes is rewritten in both places, in the
present tense.

### Distribution and versioning — [references/distribution.md](references/distribution.md)

- Vendored into each consumer with `git subtree`, at `plugin-dev/`.
- Consumers vendor the `dist-vX.Y.Z` split ref, never the source tag.
- A tag always, never `HEAD`.
- A separate repository from the plugins that consume it.
- **The hooks ship as a plugin rooted at the shipped tree**, `plugin-rig`,
  enabled per consumer at project scope: a hook command changes with a release,
  not by rewriting each consumer's settings. `install.sh` vendors and imports in
  one invocation and leaves `.claude/settings.json` alone.
- No `denyWrite` entry: the hooks run from the plugin cache, outside the project
  (a sandboxed write there is not expected, not probed), and the vendored tree
  is as writable as the justfile naming it.
- The first install is `curl … | bash` at a dist tag.
- `install.sh` takes its target from `$PWD`, not an argument.
- The update flow lives in `update.sh`, not in the recipe body.
- Migration notes ship in the dist tree and are printed, never applied; a
  breaking release's note says so in its first line, from 0.15.0 on; earlier
  notes carry no marker, so an unmarked note before 0.15.0 says nothing.
- `plugin-dev/.claude-plugin/plugin.json`'s `version` is the toolkit's version
  source of truth, not the tags alone; a copy vendored before 0.21.0 holds it in
  `plugin-dev/VERSION`, which the update still reads.

### The release flow — [references/release-flow.md](references/release-flow.md), [references/release-branch.md](references/release-branch.md), [references/release-manifests.md](references/release-manifests.md)

- The manifest holds the *last released* version, and `just release` bumps from
  there.
- A first release publishes the manifest version as-is, detected by tag alone.
- The marketplace entry is bumped if present and created if absent.
- **A root `release.manifests` lists extra manifests** whose `.version` the one
  release commit bumps with `plugin.json`'s, read from the commit and checked
  for equality before any side effect. A wrapper recipe or a `prerelease` step
  cannot do it, since neither sees the tier on every path; a resume refuses a
  tag over mismatched extras rather than finishing it. A path holding a newline
  cannot be listed.
- No interactive confirmation.
- The consumer's commit gate is named `precommit`.
- `release` depends on `prerelease`, never on `precommit` directly.
- The default branch is read from `origin/HEAD`. A release runs from it or from
  `dev` without changing branch and pushes the tag's commit to it, never `dev`.
- **From `dev`, a `main` held by another worktree is refused before any commit
  or tag**, by running git's own fetch as a no-op rather than parsing
  `git worktree list`, on git 2.35 and later, which refuse that fetch; a resume
  is unchanged.

### Recovery and the pre-flight state checks — [references/recovery.md](references/recovery.md), [references/failed-release.md](references/failed-release.md), [references/clean-tree.md](references/clean-tree.md)

- `check-version.sh` detects a half-landed release.
- An empty local tag list is checked against origin first.
- **A push redirected away from origin is refused** when `remote.origin.pushurl`
  is set at all rather than when it "diverges"; `pushInsteadOf` is a stated
  bound, not refused.
- **A release origin has moved past is refused with nothing public**, and its
  hint merges origin's `main` and resumes: the tag fixed the release, and the
  release commit inside the pushed `main` is all publishing needs, so the resume
  pushes the merged `HEAD`. A resume refuses a tag off `HEAD`'s history.
- **`resume-release` completes one** — the last steps, `push_dist` included for
  an opted-in plugin, are an idempotent block that probes remote state before
  acting.
- A refusal carries the diagnosis and the next command.
- A commit a consumer's gate refuses, or a manifest write that fails, is rolled
  back.
- The clean-tree check exempts only the gitlore memory gitlink, and in the
  plugin repo the root `TASK.md` and `TODO.md`, which the release commit takes
  as they are on disk, an unmerged one refused; it compares both the worktree
  and the index to HEAD, and reads the tree whatever submodule ignore setting
  the consumer has: a moved gitlink refuses, untracked files inside a submodule
  pass.
- **`update-plugin-dev` leaves a moved memory pointer pending**: the pull runs
  with the memory submodule's changes ignored, so it commits nothing and moves
  nothing outside `plugin-dev/`, whatever state the memory checkout is in, and a
  staged pointer is unstaged for the pull and restored after, except on a merge
  conflict, where the update prints the command that restores it; any other
  tracked change, or another submodule's moved gitlink, refuses first.
- **`install.sh` leaves a moved memory pointer pending the same way**, by a copy
  of the update's exemption, so a store mounted before vendoring does not block
  the first install; a staged pointer is restored unconditionally, since an add
  cannot stop on a conflict.

### The dist branch — [references/dist-branch.md](references/dist-branch.md)

- A plugin opts in with a `dist.include` allowlist at its root.
- An allowlist, not a denylist; paths are literal.
- The tree is built with plumbing from the release commit.
- Validation runs in the pre-flight on `HEAD`, and again on the release commit
  before anything is pushed; a failure there undoes the release commit and tag.
- A plugin's `dist.validate-allow` names, by exact path, the warnings validation
  accepts, read from the commit validated.
- A `just build` recipe, when the plugin has a `dist.include` and a public one,
  runs in a copy of the commit's files with no `.git`; the tree is the commit's
  entries with the build's additions, changes and deletions under the listed
  paths. A justfile that does not parse is refused, never read as "no build".
- The dist commit names its source in its subject, the branch is pushed without
  force, and `dist-vX.Y.Z` is a lightweight tag that is never moved.
- A missing `dist.sh` beside a plugin with `dist.include` is a refusal.
- User documentation ships in `manual/`; design stays in `docs/` and never
  ships.

### Gate sentinels — [references/gates.md](references/gates.md)

- Opt-in, in `gates.just` and `run-bats.sh`.
- The functions travel as an interpolated prolog.
- The consumer declares the inputs, and the cache is true only while every check
  reads inside them.
- Tool versions are an exported `PLUGIN_DEV_GATE_TOOLS`, empty by default.
- A pass is recorded only against the hash taken before the checks, and never
  from a hash that failed.
- A tree with unmerged paths is refused before the cache or a formatter.
- One guard per recipe body, enforced.
- Names are toolkit-neutral, with no aliases.
- The quiet runner shows the log whenever bats failed with nothing else to show,
  and keeps it only then.
- gitlore's per-suite bats cache stays out.

### The reference check — [references/check-refs.md](references/check-refs.md)

- `check-refs.sh` runs from the consumer's `precommit`, not only at release.
- A reference is a Markdown link, image or reference definition, never a
  backticked path.
- Files are read from disk: every Markdown file git does not ignore, tracked or
  not.
- Frozen dated records a consumer keeps under `docs/changelog/` are exempt from
  resolving by default, and `plans/` is never read, as `check-size` skips it.
- **Shipped stays shipped, with no exemption**: given a `dist.include`, a link
  from a shipped file must reach a shipped file git lists.
- With a `dist.include` and a public `build` recipe, the run builds in a scratch
  copy first and takes the listed paths from it, all else from the working tree,
  so `precommit` judges what the release ships. That is one build per
  `precommit`.
- `release.just` gains a `check-refs` recipe that nothing depends on.

### The size check — [references/size-check.md](references/size-check.md)

- A file's size is its bytes, as `wc -c` counts them, not its lines.
- Two fixed caps: 20000 for every counted file, 10000 for any `SKILL.md`.
- Dated records a consumer keeps under `docs/changelog/` are counted.
- `check-size.sh` is a shipped script run uncached, wired by hand.
- A root `size.exempt` lists overages, each with a reason, and refuses stale
  entries.

### The frontmatter check — [references/frontmatter-check.md](references/frontmatter-check.md)

- `claude plugin validate` passes frontmatter that is not YAML, and a shipped
  check refuses it as toolkit policy, though such a file may load.
- `description` is required in every kind, and `name` in a skill and an agent; a
  skill's `name` must be its directory's and an agent's need not match its file.
  A command's `name` is optional. All of it is toolkit policy, stricter than
  Claude Code: the validator warns on a missing `description` and is silent on
  an absent `name`.
- PyYAML parses the block, not awk, and the Python is embedded and run as
  `python3 -I`, under the checked repo's `.venv/bin/python3` or else the one on
  PATH, so a shell without direnv still runs it.
- `check-frontmatter.sh` is a shipped script run uncached, wired by hand, and
  needs a venv the consumer adds.
- Runtime loading was not probed.

### The mode check — [references/mode-check.md](references/mode-check.md)

- A vendored script flipped to 644 by a later consumer commit passes every gate
  that calls it as `bash <script>`, so only a check in the consumer's own gate
  sees it; a producer test and an `update.sh` warning never do.
- The rule is by content, not a list: a file starting with `#!` must be
  executable, and every shipped `#!` script is, including those only run via
  `bash` or sourced.
- Modes are read from disk with `[ -x ]`, not the index.
- It checks only the directory it lives in.
- `check-modes.sh` is a shipped script run uncached, wired by hand.

### This repo's own release

- The toolkit releases `plugin-dev/` with the shipped `release.just`, the root
  justfile exporting `PLUGIN_DEV_PLUGIN_ROOT=plugin-dev`; the root
  `dist.include` is the one list of shipped files, so one release path serves
  consumers and the toolkit alike.
- `PLUGIN_DEV_PLUGIN_ROOT` is the plugin's directory relative to the repo root,
  default `.`. With it set, the manifest, `dist.sh`'s listed paths and the
  dogfood copy are read under that directory, and the dist tree holds its
  contents at its root. `dist.include`, `dist.validate-allow`,
  `release.manifests` and the `build` recipe stay at the repo root; the
  `release.manifests` paths are relative to the repo root.
- The repo root holds no manifest, so here the dogfood hooks stay silent and the
  version-guard does not guard `plugin-dev/`'s manifest, whose version the
  release owns.

### The version-guard hook — [references/version-guard.md](references/version-guard.md)

- **The deny is dual-channel, on stdout with exit 0.** The manifest is located
  from `CLAUDE_PROJECT_DIR`, never the drifting payload `cwd`, and an Edit is
  applied and re-read rather than pattern-matched.
- The deny message branches on whether the plugin has ever released.

### The dogfood launcher — [references/dogfood.md](references/dogfood.md), [references/dogfood-sync.md](references/dogfood-sync.md)

- The session loads a real copy at `dist/plugin/`, not a symlink.
- The copy is the whole repo tree minus what git ignores, every `.git` and
  itself, or only the `dist.include` paths when the plugin has one.
- The plugin root is the repo root, or the directory `PLUGIN_DEV_PLUGIN_ROOT`
  names; the hook modes read it from the root justfile, never the environment.
- The copy syncs only on `just dogfood`.
- A launch with no copy exports the copy's path anyway.
- `dogfood.sh` carries `sync`, rooted at the script's own location, and
  `pre-tool` and `session-start`, rooted at `CLAUDE_PROJECT_DIR` and silent
  where it holds no plugin manifest; never a payload `cwd`.
- The copy guard denies an edit into `dist/plugin/`, compared on physical paths,
  and does not rewrite it.
- `session-start` reports a session that does not load the copy, a missing copy
  directory, and a missing `jq`.
- A failed sync is loud, and every refusal comes before the copy is made.
- With a `dist.include` and a public `build` recipe, the sync builds in a
  scratch copy of the working tree and syncs the listed paths from it; the
  worktree gains nothing, and a failed build leaves `dist/plugin/` as it was.
- The shim exports `CLAUDE_CODE_PLUGIN_DIRS` rather than passing `--plugin-dir`,
  and execs the next `claude` on PATH. The shim never syncs.
- The shim appends `<root>/dist/plugin/bin` to PATH unconditionally, after the
  user's entries, with no probe for the copy, the directory or a prior entry.
- `just dogfood` syncs and does nothing else: it starts no `claude` and depends
  on no gate.
- Claude Code refuses a sandboxed write into the loaded copy, so `dist/plugin`
  gets no `denyWrite` entry.
- The hooks ship in the plugin; `.envrc`, `.gitignore` and `clean` are
  documented, not edited, and the sync refuses until git ignores the copy.
- Existing consumers migrate by a printed note; breaking the hand-copied shims
  is accepted.

## Limitations — [references/limitations.md](references/limitations.md)

What the toolkit does not do, or does only at a known cost. Each is argued in
the node.

- **Hybrid Python+plugin repos (e.g. edify) are out of scope.**
- **`release` is not atomic, but it is recoverable.**
- **No automated propagation.**
- **Subtree pull requires the toolkit URL be reachable.**
- **The hooks fire only in a consumer that installed the `plugin-rig` plugin.**
- **Toolkit updates may require a consumer justfile edit.**
- **The shipped scripts carry a high comment volume, accepted rather than
  unnoticed.**
- **A dogfood session launched from a subdirectory runs without its project
  hooks.**
- **The dogfood sync is unprobed against macOS rsync.**
- **Solo-author workflow assumed.**
- **A gate's input list is partly unchecked.**
- **The reference check reads Markdown links and nothing else.**
- **No standardised hook library yet.**

## History

Git carries how the toolkit got here: a design-significant change carries a
commit body with the why from now on; an older commit may have only a subject,
and the removed dated records stay readable in history under `docs/changelog/`.
This document states what the toolkit *is*.
