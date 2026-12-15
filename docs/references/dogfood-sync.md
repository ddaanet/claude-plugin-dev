# The dogfood sync

Why the dogfood copy is the source set below, why it is promoted only by
`just dogfood`, and why a failed sync is loud. The launcher around it — the
copy, the guards, the shim and the hook wiring — is argued in
[dogfood.md](dogfood.md), and the conclusions these arguments support are listed
in [../design.md](../design.md).

## The source set: the allowlisted paths, or the whole tree, minus what git ignores

Without a `dist.include` at the root, `dogfood.sh sync` copies everything git
does not ignore, tracked or not. With one, it copies only the listed paths, by
the rules below. In both cases the paths are read from the working tree and the
ignored paths drop out.

`git ls-files -z -o -i --exclude-standard --directory` lists the untracked
ignored paths, in the root and recursively in each initialised submodule, which
the root's listing never enters (`--recurse-submodules` does not support `-o`).
Each entry, prefixed with its submodule path and anchored with a leading `/`,
goes to `rsync -a --delete --delete-excluded --from0 --exclude-from=-`, along
with two hard excludes:

- `.git`, unanchored, so a nested repository's `.git` — the `memory/` gitlink's,
  for one — stays out too;
- `/dist/plugin/`, the copy itself, so a sync never recurses into it even where
  `dist/` is not ignored. Other build output under `dist/` is expected to be
  git-ignored and drops out through the list.

A tracked file that matches an ignore pattern is kept, because `-o -i` lists
only untracked paths. Deletions propagate: a path that stops being source leaves
the copy. The list is written in full before rsync starts, so a git failure in
any repo stops the sync rather than leave rsync on a partial list.

Entries are refused rather than escaped. An ignored entry holding `*`, `?`, `[`,
`]` or a backslash aborts the sync, naming the path, before rsync runs or
`dist/` is touched. rsync reads the first four as wildcards, and a backslash
counts as an escape only in a pattern that also holds a wildcard (probed on
rsync 3.5.0), so no escaping is right for every entry. `--directory` collapses a
wholly ignored directory into one entry, so only those collapsed names,
submodule prefix included, are checked, and they are all rsync is given.

**Rejected: a `--files-from` list of tracked and untracked files**, the obvious
source set. It fails twice
([research](../../plans/2026-09-26-dist-copy-dogfood-launcher/reports/research-probes.md)):
deletions do not propagate under `--delete`, and a tracked file deleted in the
worktree but not yet committed is still listed, so every sync exits 23 until the
deletion is committed.

### With a `dist.include`

`dist.sh paths <root>` reads the allowlist from the working tree, applies the
line rules and refuses a listed path absent from it
([dist-branch.md](dist-branch.md)). The copy then holds what the dist branch
will hold, so a plugin dogfoods the tree it publishes and a path the list leaves
out is missing from the session before it is missing from the directory.

`dist.sh` writes its list to a file, never a pipe, and its status decides: 0
takes the allowlist, 3 (no `dist.include`) syncs as above, and 1 or any other
status refuses the sync before `dist/` is touched. A `dist.include` with no
`dist.sh` beside `dogfood.sh` refuses too, since copying without the list would
ship what the list leaves out.

rsync gets one NUL-delimited filter file as a merge, in this order:

1. the excludes above, so an ignored file inside a listed directory stays out;
2. for each listed path, a rule for each of its parent directories;
3. the path itself, or for a directory the directory and everything under it;
4. `- *` for the rest.

`--delete --delete-excluded` stay, so a file deleted from a listed directory,
and every unlisted path left by an earlier sync, leaves the copy. An untracked
file inside a listed directory is copied: the list names paths, not tracked
files, as in the whole-tree case. A listed symlink takes the rule of a file and
is not descended into; the dist tree refuses any symlink, so the copy is the
more permissive of the two, and the release is what stops it.

### With a `build` recipe

A plugin with a `dist.include` and a public `build` recipe ships what that
recipe generates, so the dogfood copy holds it too. Run in the working tree, the
build would leave its output there, untracked, and git-ignoring it would drop it
from the copy; so the sync builds elsewhere:

1. `dist_has_build` asks the root's own justfile, before any copy is made, so a
   plugin with no `build`, or no `dist.include`, is never copied and syncs as
   above. A justfile that does not parse, or no `just` on PATH, refuses the
   sync: reading either as "no build" would sync a copy that lacks what the
   release ships.
2. `dist_copy_worktree` copies the working tree to a scratch directory: the
   uncommitted edits and untracked files, a submodule's files, minus the ignored
   paths, every `.git` and `dist/plugin/`. The ignored-path excludes apply to
   this copy only: the second rsync has none, so a file the build generates is
   synced even where git ignores it.
3. `dist_run_build` runs `just build` in the copy, its stdout sent to stderr. A
   non-zero exit refuses the sync, naming the build.
4. `dist.sh paths <root> <copy>` reads the list from the root, never from the
   copy, so a build that rewrites `dist.include` changes nothing, and refuses a
   listed path the copy lacks after the build. The filter rules then tell file
   from directory in the copy, and rsync syncs from it to `dist/plugin/`. This
   sync adds `--checksum`: a build can fix or preserve a file's mtime, and
   rsync's size and mtime check would then keep the old content of a file whose
   size did not change. The sync without a build keeps that check.

Every refusal, the failed build included, comes before `dist/plugin/` is made or
touched, so the copy a session loads is never half built. The scratch directory
is removed on every exit. The worktree gains nothing: the build's files exist
only in the scratch copy.

git's repository-local variables (`git rev-parse --local-env-vars`) are unset
for the copy's listings, in a subshell, and for the build. An inherited
`GIT_INDEX_FILE` would otherwise make the listing of a submodule fail or read
another index, and a git command in the build would act on the real repository.
The caller's shell keeps them.

**Rejected: building in the working tree.** It leaves generated files among the
source, and ignoring them for git drops them from the dogfood copy.
**Rejected: syncing from the worktree, then building in `dist/plugin/`**: the
session would load a half-built copy whenever the build failed.

## The plugin root is the repo root, or `PLUGIN_DEV_PLUGIN_ROOT`

`install.sh` refuses a repo without a root `.claude-plugin/plugin.json`, so
every consumer has the root layout and the sync copies from the repo root. This
repo is the one plugin whose root is a subdirectory, `plugin-dev/`. It sets
`PLUGIN_DEV_PLUGIN_ROOT`, the same variable `release.sh` and `dist.sh` read, so
the copy holds what the `dist` tree holds: the manifest, the ignored paths and
the `dist.sh` listed paths are read under that directory, and `dist.include`,
the justfile and the build stay at the repo root. A directory with no manifest
refuses the sync. Other nested layouts, such as edify's `plugin/`, stay out of
scope for the release flow.

The hook modes find the directory from the root justfile, with
`just --dump --dump-format json` run in the project root, not from the
environment. A hook runs under Claude Code, whose environment the justfile's
export never reaches, and a second copy of the value in `.envrc` can go stale
without a word and reaches a session only through direnv; the justfile is the
one source, and `just` is the parser of its own grammar, where a `sed` over the
line would miss an import or a quoting form. The dump parses and evaluates
nothing, and the hook accepts only a string literal: `just --evaluate` would run
a backtick assigned to the variable, from a hook that fires in every project a
session opens, so a computed value reads as unset. The call costs about 20 ms on
each `pre-tool` run, since a project with no plugin must still exit before its
payload is read. Without `just`, `jq`, a justfile or the variable, the hooks
keep the root layout.

## Sync only on `just dogfood`

The copy is synced at one moment: `just dogfood`. Nothing else promotes it — not
an edit, and not a launch, a relaunch or any other `claude` through the shim,
each of which loads the copy as it stands.

The trade-off follows from what Claude Code re-reads, and when:

- skill bodies, commands, `.mcp.json` and output styles need `/reload-plugins`
  whatever loads them;
- agent definitions and hook events need a new session;
- only hook-script and `bin/` bodies are read on every call.

Syncing on each edit would buy liveness for that last class alone, and that
class is exactly where liveness hurts: a half-edited hook script goes live in
the session that is still editing it. So there is no `PostToolUse` sync, no
liveness marker and no lock. Two syncs that collide fail loudly and succeed on
re-run (see "Sync failure is loud").

A promotion syncs the whole source set however it changed, so a change made
through Bash needs no matcher of its own, and whether `PostToolUse` hooks fire
for a subagent's tool calls does not arise.

The cost is a step. An agent definition or hook event goes live through
`just dogfood` and then a relaunch, two acts where a syncing launch would take
one, and a fresh clone, or a `clean` that took the copy, has none until the
first `just dogfood`.

**Rejected: sync on edit.** A project `PostToolUse` hook matching
`Write|Edit|NotebookEdit|Bash`, with `PostToolUseFailure` for failing Bash
calls, would re-run the sync after each call, gated by an environment marker so
that only a session launched through the shim syncs, and serialized by a `mkdir`
lock with a stale-lock break. It costs a sync on every tool call — a no-op sync
measured 60 to 108 ms across four repositories, `git ls-files` included
([research Q2](../../plans/2026-09-26-dist-copy-dogfood-launcher/reports/research-probes.md))
— and it makes half-edited hook scripts live in the session editing them. The
marker and the lock each carry a failure mode of their own, a killed sync
stranding its lock among them, that promotion-only syncing does not have.

**Rejected: sync at launch.** A shim that synced before its exec would make a
relaunch a promotion. But every `claude` that reaches the shim is a launch to
it, whatever its arguments: `claude --version`, a `claude mcp list` typed in a
second terminal, a script's `claude -p` — gitlore's evals start one per turn
under `just prerelease`. Each would re-promote the tree repo-wide, under every
live session, half-edited hook scripts included, with nobody choosing to:
restarting `claude` is not a decision to ship the working tree. A skip when
`CLAUDE_CODE_PLUGIN_DIRS` already equals the copy would cover only a `claude`
started inside a dogfood session, which the shim's exported PATH strip already
keeps off the shim, and would leave every other launch syncing.

### A launch with no copy exports the path anyway

With no `<root>/dist/plugin`, the shim sets `CLAUDE_CODE_PLUGIN_DIRS` at it all
the same and execs, silently. Probed on CC 2.1.301: `claude -p` with the
variable naming a directory that does not exist exits 0, answers on stdout and
writes nothing to stderr; the missing entry is only a load error (the `/plugin`
Errors tab, and `1 error during load` in the `/reload-plugins` summary). A
headless session fed `/reload-plugins`, then a plugin directory created at the
exported path, then `/reload-plugins` again, reported 16 plugins and that one
error, then 17 plugins and none. The first `just dogfood` of a running session
therefore needs `/reload-plugins` and no relaunch. The interactive command was
not run; it shares the code path, which is unconfirmed.

The shim says nothing; `session-start` does. A match on the variable is silent
only when the copy is a directory. With the path named and no directory there,
the hook tells the user to run `just dogfood` and then `/reload-plugins`, no
relaunch; a regular file at `dist/plugin` is the same case. A session that does
not name the path has no variable to reload and is told `direnv allow` and a
relaunch, preceded by `just dogfood` when there is no copy. Creating the copy at
launch would be a sync under another trigger.

**Rejected: warn in the shim and leave the variable as it came.** That was the
earlier design. It started a plain session whose variable never named the copy,
so the first `just dogfood` needed a relaunch, and the TUI hides a warning
printed before the exec.

**Rejected: refuse the launch.** A shim that exited instead would leave no
`claude` through it while the copy cannot be made — `rsync` missing, say — short
of a hand-typed launch past the shim, in a form for each shell.

Every refusal of the sync, `rsync` missing included, comes before it makes
`dist/plugin` (see "Sync failure is loud"), so a refused first sync leaves no
copy rather than an empty one the session would load in silence. The check is
for presence only: a copy that lags the source is the design.

## Sync failure is loud

`just dogfood` exits non-zero with rsync's stderr as rsync wrote it. The script
never redirects rsync's stderr, not even to hide the `skipping non-regular file`
line the command sandbox provokes, because a blanket redirect silences every
unanticipated message along with the anticipated one. Each refusal of the sync's
own — no manifest, `dist/plugin/` not git-ignored, a pattern character, no
`rsync` on PATH — is one `dogfood:` line naming the path or the command, with
`dist/` untouched.

## `just dogfood`

A `release.just` recipe, `bash "{{toolkit_prefix}}/dogfood.sh" sync` like its
neighbours, and the one promotion: it syncs and nothing else, and starts no
`claude`. It depends on no gate, since it publishes nothing and writes only the
git-ignored copy. After it, a skill body, a command, `.mcp.json` or an output
style goes live on `/reload-plugins`, and an agent definition or hook event on a
relaunch through the shim.

## Bounds accepted

**macOS rsync is unprobed.** The sync was probed with rsync 3.4.1 and 3.5.0 on
Linux only. Recent macOS ships `openrsync` as `/usr/bin/rsync`, older versions
rsync 2.6.9, and whether either accepts `--from0`, `--exclude-from=-` and
`--delete-excluded` together is not established. A failure there surfaces as a
failed sync.

**Benign rsync exits read as failures.** A file vanishing mid-sync makes rsync
exit 24, and two concurrent syncs can collide. Both are reported and repaired by
a re-run: rare false alarms, accepted rather than matched and hidden.

**The copy lags the source by design.** A session runs what was last promoted,
not the working tree, and a Read through a copy path returns promoted content.

**Promotion is repo-wide.** Hook-script and `bin/` bodies are read on every
call, so a `just dogfood` in one session changes what every other live session
in the same repository runs.

**A sandboxed sync cannot read `.mcp.json`.** The command sandbox masks a set of
dotfiles in the project root, `.mcp.json` the one plugin component among them,
and the sync does not exclude the masks, which are untracked and not ignored. A
char-device mask makes rsync print `skipping non-regular file`, exit 0 and leave
the copy's existing `.mcp.json` alone, so a changed MCP config goes stale
silently (rsync 3.4.1). A zero-byte read-only mask is copied as an empty regular
file, into a plugin that ships no `.mcp.json` as well, and stays until the next
unsandboxed sync deletes it (probed with a simulated mask on rsync 3.5.0, in the
deliverable review's code report). Claude Code accepts it silently, on CC
2.1.294: the plugin loads, no server is listed and no error shows, and the
loader logs a JSON parse error to its debug log and loads no servers from the
file; only `claude plugin validate` on the copy fails, with "Unexpected EOF".
The other masked names land the same way and cost bytes. It bites only a sync
run through an agent's sandboxed Bash, `just dogfood` or `dogfood.sh sync`,
since the shim never syncs, and the manual says to promote from the human's own
shell.

**The copy carries non-plugin content.** Without a `dist.include`, directories
such as `plugin-dev/` and the `memory/` gitlink's files land in `dist/plugin/`.
Claude Code loads only the plugin component directories, so this costs bytes,
not behaviour; the Q2 timings include it.
