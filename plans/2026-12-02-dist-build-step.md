# Design: a build step in the dist build

2026-12-02. Requested by the handoff plugin. The decisions under "Decided" were
settled one by one with my human partner; "Contract" is what they require of the
code; "Tasks" is the order of the work.

## Why

`dist.sh` ships only files already in the release commit. handoff's ports to
Vibe, Codex and agy need each skill to carry its own copy of the shared
checkpoint modules, because those hosts let no skill reach a directory outside
its own. So handoff commits generated copies, which are noise in every diff and
review, and the Codex port would add about 16 more. The port waits on this.

## Decided

1. **The shipped build is validated before anything is pushed; reproducibility
   is not checked.** The pre-flight builds and validates `HEAD` before the bump.
   The release commit is then built and validated on every release and resume,
   after the tag is cut and before `main` is moved or pushed, and `push_dist`
   publishes that result without building again. Rejected: building in
   `push_dist`, after `main` and the tag are public, where a build that breaks
   on the new version leaves a release that can be neither resumed nor followed
   by another. A resume never rebuilds a `dist` already on origin: it takes the
   tip whose subject names the release commit. Building twice to compare would
   double the cost and miss what varies by machine or day.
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
  A generated file is taken even when git ignores it, and a file the build added
  or changed is stored as the bytes it wrote, with no attribute applied.
- **Checks see the built tree.** A listed path matching nothing, a symlink, a
  gitlink, the manifest, `check-refs --tree`, the warnings and
  `claude plugin validate --strict` all judge the result after the build.
- **`check-refs` on disk**, once a build ran, takes the paths `dist.include`
  lists from the built copy, both the Markdown it reads and the targets that
  exist: a file the build generated, changed or deleted there is judged as the
  release would ship it. Everything else is read from the working tree, as
  today, and what the build does outside the listed paths does not count.
- **`just dogfood`** refuses a failed build before `dist/plugin/` is touched.
- The size, frontmatter and mode checks still read source files only.

## Consequences for the work

- `release-publish.sh` (19925 bytes) is near the 20000-byte cap. The copy and
  the run are needed by `dist.sh`, `dogfood.sh` and `check-refs.sh`, so they go
  in one new sourced file, `toolkit/dist-build.sh`, which already holds
  `list_ignored`.
- `push_dist`'s comment, `docs/references/dist-branch.md` "Reproducible commits"
  and `recovery.md` say the same inputs rebuild the same sha. With a build that
  holds only if the build is deterministic; all are reworded to rest on the
  tip's subject.
- A consumer with an unrelated `build` recipe would see it run, so the release
  ships a migration note marked breaking.

## Bounds accepted

- `build` has no git history and nothing git ignores, such as `.venv`. `just`
  also evaluates top-level assignments when it runs a recipe, so a justfile with
  a top-level git backtick fails in the copy; it fails loudly.
- Whatever the build leaves under a listed path ships, by-products included: a
  Python generator that imports a module from a listed `scripts/` ships its
  `__pycache__`. The recipe has to avoid or remove them.
- A release whose build or validation fails on the release commit undoes that
  commit and its tag, both still local, so the same command runs again, gate
  included. Rejected: a fix commit under a moved tag, which ships without the
  release gate and which a `precommit` running `check-version` refuses.
- A resume undoes nothing, since commits may sit on top of the release and
  `main` or the tag may be public. A build that fails there every time has no
  command that clears it. It takes a run that stopped for another reason first,
  and then a build that fails on the release commit.

## Tasks

Each task is one commit with its tests and the docs it names, reviewed as it
lands. Steps are contracts, not code. A new suite is also described in
`tests/CLAUDE.md`.

1. **Split `release-publish.sh`.** It has 75 bytes left. `dist_preflight`,
   `dist_opted_in` and `push_dist` move unchanged to a new sourced
   `toolkit/release-dist.sh`. A pure move, with the references it forces:
   `release.sh`, `tests/dist-tree-test.sh`, `docs/toolkit-layout.md`, the
   manual's count of `release-*.sh` files.
2. **Build and validate before the first push.** A new step in `release.sh`, for
   an opted-in plugin, after `push_target` and before `move_main`, in both
   modes.
   - It reads origin's `dist` tip. A tip that names this release commit is taken
     as it stands, with no build and no validation. Otherwise it builds the tree
     of the release commit, validates it and makes the dist commit on that tip.
   - `push_dist` builds nothing: it keeps its tag probes and its pushes, and
     publishes the commit that step made.
   - In release mode, a refused build or a failed validation, with `HEAD` still
     at the release commit, puts the repository back as it was before the bump:
     the tag is deleted, `git reset --soft` takes the branch to the previous
     commit, and the manifests and handoff files are restored as `rollback_bump`
     does. A mixed reset would unstage a `memory` pointer the release commit
     took, and the next run, which does not stage it, would release without it
     (probed). A first release made no commit, so only its tag goes. The hint
     says to fix what was reported and run the same command again. With `HEAD`
     elsewhere nothing is undone and the error says so.
   - In resume mode nothing is undone, and the hint names `just resume-release`.
     A failure to read origin is not a refusal: in both modes it keeps the
     commit and the tag and names the resume, as `ls_remote_sha` does.
   - Tests, in a new `tests/release-dist-prepush-test.sh`: a validation that
     passes at `HEAD` and fails on the release commit pushes nothing and leaves
     `HEAD`, the tags, the manifests, a dirty `TASK.md` and a staged `memory`
     pointer as they were, from `main`, from `dev` and on a first release; the
     same command then succeeds once the cause is gone; a resume that fails
     there keeps the commit and tag; a resume whose `dist` landed validates
     nothing. A rejected push of `dist` still comes after the tag push, so the
     suites covering it stay as they are.
   - Docs: `dist-branch.md` ("Validation runs in the pre-flight", "Reproducible
     commits"), `recovery.md` (466 bytes left under the cap), `design.md`, the
     manual's `dist-branch.md`, the `release.just` header.
3. **The build in `dist.sh tree`.** `toolkit/dist-build.sh` gains what the three
   callers share: detecting `build` in a directory, and running it there. Every
   message opens with the calling script's own prefix.
   - Detection looks only at a justfile in that directory, never a parent's, and
     matches `build` as a whole recipe name.
   - `dist.sh tree` follows "The copy", "The run", "What is taken" and "The
     commit's entries" above. Its stdout is the sha alone.
   - Tests, in a new `tests/dist-recipe-test.sh`: a file generated under a
     listed path ships, ignored or not, with its execute bit; one outside does
     not; a changed and a deleted file; a build that writes nothing gives the
     sha of the same commit without the recipe, an `eol=crlf` file included; a
     generated symlink and a committed gitlink are refused; a build that edits
     `dist.include` changes nothing; a failing build, an unparsable justfile and
     a missing `just` are refused; a private `build` does not run; the caller's
     index and worktree are unchanged and no scratch directory is left.
   - Docs: `dist-branch.md`, `design.md`, the manual's `dist-branch.md`,
     `docs/toolkit-layout.md`.
4. **The build in `just dogfood`.** With a `build`, the worktree is copied to a
   scratch directory, built there, and the listed paths are synced from that
   copy to `dist/plugin/`. The ignored-path excludes apply to the first copy
   only, so a generated file git ignores is synced.
   - The copy is a third shared function in `dist-build.sh`. `dist.sh paths`
     takes an optional second directory, where the listed paths must exist; the
     list itself is always read from the root.
   - Tests, in a new `tests/dogfood-sync-build-test.sh`: the copy holds the
     generated files and the uncommitted edits, the worktree gains nothing, a
     failed build leaves an existing `dist/plugin/` untouched, and a plugin with
     no `build` syncs as before.
   - Docs: `dogfood-sync.md`, `design.md`, the manual's `dogfood.md`.
5. **The build in `check-refs.sh`.** On disk, and only with a `dist.include`, a
   `build` and no `--shipped`, it makes the same copy and follows "`check-refs`
   on disk" above.
   - Tests, in a new `tests/check-refs-build-test.sh`: a listed path that only
     the build creates passes; a link to a generated shipped file passes, and
     one to a generated unlisted file is refused; a broken link inside a
     generated Markdown file is refused, naming that file; a run inside a
     pre-commit hook of a repo with a submodule passes under `git commit` and
     `git commit -a`.
   - Docs: `check-refs.md`, `design.md`, the manual's `check-refs.md`, with the
     cost of a build on every `precommit`.
6. **The migration note.** `toolkit/migrations/v0.19.0.md`, marked breaking: an
   existing recipe named `build` now runs for a plugin with a `dist.include`, in
   a copy with no `.git` and nothing ignored; rename it if it is not the dist
   build.

## For handoff

Its `sync-checkpoint` recipe cannot become `build` unchanged: it finds its
targets by globbing the committed `agent-plugin/skills/*/checkpoint.py` copies,
and fails once they are gone (probed). The recipe has to name the skills. Its
`dist.include` does not list `agent-plugin` either.
