# Plan: extra manifests move with plugin.json in the release

2026-11-28. From `plans/2026-11-27-brief-release-extra-manifests.md` (the
handoff plugin's Vibe manifest). Approved by my human partner with the triage
defaults: the list is a root file read from the commit, resume refuses rather
than finishes, size is handled before the edit, no migration note. Tasks are
contracts, not code.

## Why

`bump_commit_tag` writes `.version` into `.claude-plugin/plugin.json` only. A
plugin shipping a second surface bumps that surface's manifest by hand before
`just release`, and its gate cannot tell a hand bump of the wrong tier, or a
forgotten one, from the right one, so the tag can carry two versions. Only the
release knows the tier, so only the release can write both.

Checked against real data on 2026-11-28: the handoff repo's
`vibe-plugin/plugin.json` and `.claude-plugin/plugin.json` both hold `0.24.0`,
its latest tag is `v0.24.0`, so its first release after the update passes the
equality check with no sync commit.

## Contract

- **Declaration: `release.manifests` at the plugin root**, opt-in by presence,
  like `dist.include`. One path per line, relative to the plugin root, read
  literally (no globs, no comments); blank lines are skipped. Read from a commit
  with `git cat-file`, never from disk: HEAD in release mode, the tag's commit
  in resume. A path holding a newline cannot be listed; the reader's comment
  states that bound. Absent: every step below is a no-op and no other output
  changes.
- **One check, `extra_manifests_check <commit> <version>`**, refuses before any
  side effect, naming the list file and each offending path: a path not in
  canonical form (leading `/`, an empty, `.` or `..` component), one that names
  `.claude-plugin/plugin.json`, repeats, or is not a regular file in `<commit>`;
  a blob that does not parse or whose `.version` is not a non-empty string; a
  `.version` unequal to `<version>`, the refusal naming both files and both
  versions. All problems are reported before the die, as `dist.sh`'s `problem`
  lines are.
- **Release mode** calls it on HEAD with the manifest's version as it stands,
  after `release_preflight` and before `bump_commit_tag`. That one equality
  covers the first release (tags HEAD, so each extra must already equal `$V`)
  and the ordinary one (manifests equal between releases). A first release
  writes nothing more.
- **`bump_commit_tag`** writes `$V` into each extra through `jq` to a `mktemp`
  file and `mv`, as it writes the manifest, and stages them in the one release
  commit. The check leaves the paths in a global array, filled by a `read -r`
  loop (no `mapfile`: bash 3.2) and always quoted; `bump_commit_tag` and
  `rollback_bump` read it there, because `rollback_bump`'s trailing arguments
  are the handoff paths, which it unstages and leaves on disk. Both of its
  callers (the handoff staging failure and the refused commit) restore the
  extras from HEAD in the worktree and the index, with the manifest.
- **Resume** calls it on the tag's commit with the tag's version, in
  `release.sh` right after it sets `release_commit` from the tag. The release
  commit stages every extra with the manifest, so a mismatch there means the tag
  names a commit no release made (a hand re-tag): refuse with
  `— nothing was done` and a hint that names the tag's commit; there is nothing
  for resume to finish. A tag whose commit carries no `release.manifests` checks
  nothing.
- **`version-guard.sh` is unchanged**: it guards only the main manifest.
- **Placement.** The reader and the check live in a new sourced sibling,
  `toolkit/release-manifests.sh`, sourced by `release.sh` beside the others and
  named in its header list. `release-publish.sh` (19357 bytes) takes only the
  write, the staging and the rollback lines. If that takes it past 20000,
  `dist_preflight` and `dist_opted_in` move to `toolkit/release-dist.sh` in a
  split commit of its own, before the feature commit, with no other change.
- **Shipped-file list**: `tests/dist-tree-test.sh` and `docs/toolkit-layout.md`
  gain `release-manifests.sh` (and `release-dist.sh` if split).

## Steps

1. **Red** (Sonnet): new suites against fixture plugin repos, fixture setup
   taken from `tests/release-handoff-test.sh`, split along these two groups, and
   further along scenario groups if either passes 20000 bytes.
   `tests/release-manifests-test.sh`, the refusals: each check bullet above
   refuses with nothing committed or tagged and the tree clean; a mismatch names
   both versions; several problems all print; absent list releases exactly as
   today. `tests/release-manifests-bump-test.sh`: an ordinary release tags a
   commit carrying both manifests at `$V`; an extra path with a space; a first
   release with equal extras tags HEAD and writes nothing; a refused release
   commit (failing pre-commit hook) rolls the extras back with the manifest;
   resume after a stopped push finishes; resume on a hand-made tag over
   mismatched manifests refuses. Registered in `tests/CLAUDE.md` as a
   `release-manifests{,-bump}` group beside `release-dist-*`, so its "eighteen
   `release-*-test.sh` suites" count stays true.
2. **Red review** by a different agent: each scenario fails on an assertion
   against the unchanged tree, not on fixture setup.
3. **Split if needed**: measure `release-publish.sh` with the green edit
   drafted; over the cap, land the `release-dist.sh` move first,
   `just precommit`, its own commit.
4. **Green** (Sonnet): `release-manifests.sh`, the `release.sh` calls, the
   `bump_commit_tag`/`rollback_bump` lines, the shipped-file lists.
5. **Docs** (Sonnet), present tense: a section in
   `docs/references/release-flow.md` (the decision, the rejected wrapper and
   `prerelease` approaches from the brief, why resume refuses), its hub line in
   `docs/design.md`; the consumer manual's release section in
   `toolkit/README.md` (19094 bytes: if the entry does not fit, a
   `toolkit/manual/` page the README points at); `docs/toolkit-layout.md`.
6. **`just precommit`, one commit, `/code-review medium`** through
   `edify:review`. Then a note in `~/code/handoff/inbox/` naming the dist tag
   once it ships; the consumer's side is theirs.
