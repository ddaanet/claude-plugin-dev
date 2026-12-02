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
   cost is one build per uncached `precommit`.

## Contract

- **Opt-in.** The build runs only for a plugin with a `dist.include` and a
  `build` recipe. Without either, every output is what it is today.
- **Detection.** `just --summary`, run in the copy, lists `build`. A justfile
  that does not parse, or a justfile with no `just` on PATH, is refused, never
  read as "no build". `--summary` omits a `[private]` recipe, so a private
  `build` does not count; the manual says so.
- **The copy.** For `dist.sh tree <commit>`, the commit's files, never the
  worktree's; submodules are empty directories. For `just dogfood` and
  `check-refs`, the working tree minus ignored paths, `.git` and `dist/plugin/`:
  the source set `dogfood.sh sync` already computes. The copy is removed on
  every exit.
- **The run.** `just build`, no arguments, in the copy's root. The variables
  `git rev-parse --local-env-vars` names are unset, since `precommit` runs
  inside a pre-commit hook and a git command in the build would otherwise act on
  the real repository. The build's stdout goes to stderr, because `dist.sh tree`
  prints a sha. A non-zero exit refuses, naming `build`.
- **What is taken.** Only paths listed in `dist.include`, read from the copied
  source before the build. Everything else the build writes is discarded, and no
  caller's working tree or index changes.
- **A build that writes nothing yields the same tree sha as no build.** Probed
  on handoff's `HEAD` with `checkout-index` and `git add -f` on a temporary
  index: same sha. `-f` is needed, since a generated file may be ignored.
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
- Also updated: `docs/design.md`, `docs/references/dogfood-sync.md` and
  `check-refs.md`, the manual's `dist-branch.md`, `dogfood.md` and
  `check-refs.md`, `docs/toolkit-layout.md`, and the `release.just` header.
- A consumer with an unrelated `build` recipe would see it run, so the release
  ships a migration note marked breaking.

## Bounds accepted

- `build` has no git history and nothing git ignores, such as `.venv`. `just`
  also evaluates top-level assignments when it runs a recipe, so a justfile with
  a top-level git backtick fails in the copy; it fails loudly.
- A build that fails only on the second run fails after the release commit and
  tag are on origin. `dist` is then not pushed, and `just resume-release`
  retries it.

## For handoff

Its `sync-checkpoint` recipe cannot become `build` unchanged: it finds its
targets by globbing the committed `agent-plugin/skills/*/checkpoint.py` copies,
and fails once they are gone (probed). The recipe has to name the skills. Its
`dist.include` does not list `agent-plugin` either.
