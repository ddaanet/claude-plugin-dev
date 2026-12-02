# Design: a build step in the dist build

2026-12-02. Requested by the handoff plugin. The decisions under "Decided" were
settled one by one with my human partner; "Contract" is what they require of the
code. Design only: the task list is written when the work starts.

## Why

`dist.sh` ships only files already in the release commit. handoff's ports to
Vibe, Codex and agy need each skill to carry its own copy of the shared
checkpoint modules, because those hosts let no skill reach a directory outside
its own. So handoff commits generated copies, which are noise in every diff and
review, and the Codex port would add about 16 more. The port waits on this.

## Decided

1. **The shipped build is validated; reproducibility is not checked.** The
   pre-flight builds and validates `HEAD` before the bump, and `push_dist`
   builds again from the release commit. `push_dist` now validates that second
   tree on every release, not only on a resume. A resume never rebuilds a `dist`
   already on origin: it takes the tip whose subject names the release commit.
   Building twice to compare would double the cost and miss what varies by
   machine or day.
2. **The build is a `just` recipe named `build`.** It adds no file and follows
   `precommit` and `prerelease`. On 2026-12-02 none of the 12 consumers had a
   recipe of that name. Rejected: a file naming a command, which the toolkit
   would have to parse; an executable `dist.build`, one more file at the root.
3. **It runs in a temporary copy of plain files, with no `.git`.** Run in the
   working directory, it would leave the generated files there, untracked, and
   ignoring them would drop them from the dogfood copy. Rejected: a clone, for
   its cost; a worktree, which a killed run leaves registered, which fires
   `post-checkout`, and which lacks the uncommitted edits dogfood copies.
   Extracting a commit took 52 to 607 ms on five consumers.
4. **`check-refs` runs the build too.** Otherwise a generated path listed in
   `dist.include`, or a link to a generated file, fails `precommit`. Rejected:
   tolerating missing files until the release, since a typo would pass too. The
   cost is one build per `precommit`, cached or not, since the manual wires
   `check-refs` as a dependency that runs ahead of the cache.

## Contract

- **Opt-in.** The build runs only for a plugin with a `dist.include` and a
  `build` recipe. Without either, every output is what it is today.
- **Detection.** `just --summary` lists `build`. On disk it runs in the plugin's
  root, before any copy is made, so a plugin with no `build` is never copied;
  for a commit it runs in the copy, the only place its justfile exists. A
  justfile that does not parse, or a justfile with no `just` on PATH, is
  refused, never read as "no build". `--summary` omits a `[private]` recipe, so
  a private `build` does not count; the manual says so.
- **The copy.** For `dist.sh tree <commit>`, the commit's files, never the
  worktree's; submodules are empty directories. For `just dogfood` and
  `check-refs`, the working tree minus ignored paths, `.git` and `dist/plugin/`:
  the source set `dogfood.sh sync` already computes. The copy is removed on
  every exit.
- **Git's variables.** On disk, the variables `git rev-parse --local-env-vars`
  names are unset before the copy's files are listed, and in every mode they are
  unset for the build. `precommit` runs inside a pre-commit hook, where an
  inherited `GIT_INDEX_FILE` makes the listing of a submodule fail or read the
  parent's index, and a git command in the build would act on the real
  repository.
- **The run.** `just build`, no arguments, in the copy's root. The build's
  stdout goes to stderr, because `dist.sh tree` prints a sha. A non-zero exit
  refuses, naming `build`.
- **What is taken.** Only paths listed in `dist.include`, read from the copied
  source before the build. Everything else the build writes is discarded, and no
  caller's working tree or index changes.
- **The commit's entries, with the build's changes over them.** For
  `dist.sh tree`, a listed file whose bytes and mode the build left alone keeps
  the commit's blob and mode; only a file the build added, changed or deleted
  differs. So a build that writes nothing yields the same tree sha as no build,
  and a gitlink under a listed path is still seen and refused. Re-adding the
  whole copy to an index gives neither: attributes such as `eol=crlf` rewrite
  blobs nobody touched, and an empty submodule directory vanishes (both probed).
  A generated file is taken even when git ignores it.
- **Checks see the built tree.** A listed path matching nothing, a symlink, a
  gitlink, the manifest, `check-refs --tree`, the warnings and
  `claude plugin validate --strict` all judge the result after the build.
- **`check-refs` on disk** reads the Markdown files it reads today plus the
  generated ones under a listed path, and a generated file under a listed path
  counts as an existing target. Other generated files do not.
- **`just dogfood`** refuses a failed build before `dist/plugin/` is touched.
- The size, frontmatter and mode checks still read source files only.

## Consequences for the work

- `dogfood.sh` (18421 bytes) and `release-publish.sh` (19925) are near the
  20000-byte cap. The copy and the run are needed by `dist.sh`, `dogfood.sh` and
  `check-refs.sh`, so they go in one new sourced file, with `list_ignored` moved
  there from `dogfood.sh`. The move is its own commit, before the feature, and
  adds the file to `tests/dist-tree-test.sh`.
- `push_dist`'s comment and `docs/references/dist-branch.md` "Reproducible
  commits" say the same inputs rebuild the same sha. With a build that holds
  only if the build is deterministic; both are reworded to rest on the tip's
  subject. "Validation runs in the pre-flight" changes with decision 1.
- Also updated: `docs/design.md`, `docs/references/dogfood-sync.md`,
  `check-refs.md` and `recovery.md` (its "rebuilt reproducibly"), the manual's
  `dist-branch.md`, `dogfood.md` and `check-refs.md`, `docs/toolkit-layout.md`,
  and the `release.just` header.
- A consumer with an unrelated `build` recipe would see it run, so the release
  ships a migration note marked breaking.

## Bounds accepted

- `build` has no git history and nothing git ignores, such as `.venv`. `just`
  also evaluates top-level assignments when it runs a recipe, so a justfile with
  a top-level git backtick fails in the copy; it fails loudly.
- Whatever the build leaves under a listed path ships, by-products included: a
  Python generator run from a listed `scripts/` ships its `__pycache__`. The
  recipe has to avoid or remove them.
- A build that fails only on the second run fails after the release commit and
  tag are on origin. `dist` is then not pushed. `just resume-release` rebuilds
  the same commit, so it clears a passing failure only. One that repeats, such
  as a build that breaks on the bumped version, blocks the resume every time,
  and the next release too, which refuses while the marketplace is behind.

## For handoff

Its `sync-checkpoint` recipe cannot become `build` unchanged: it finds its
targets by globbing the committed `agent-plugin/skills/*/checkpoint.py` copies,
and fails once they are gone (probed). The recipe has to name the skills. Its
`dist.include` does not list `agent-plugin` either.
