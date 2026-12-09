# The dist branch

Why a plugin can publish a branch holding only its shipped paths, why the paths
are an allowlist, why the tree is built with plumbing, and why the commit names
its source. The marketplace entry that follows the branch is in
[release-flow.md](release-flow.md); the resumable tail that pushes it is in
[recovery.md](recovery.md); the dogfood copy that mirrors the same set is in
[dogfood-sync.md](dogfood-sync.md). The conclusions these arguments support are
listed in [../design.md](../design.md).

## Why a branch

The Anthropic plugin directory refuses a plugin folder that holds a gitlink. A
plugin whose repo root is its plugin folder and that mounts a submodule there,
as the gitlore `memory` mount is, cannot be submitted from `main`. The
alternatives, all rejected:

- **A `git subtree split` of a subfolder.** It needs the plugin to live in a
  subfolder. Every consumer has the root layout, and `install.sh` refuses a repo
  without a root `.claude-plugin/plugin.json`.
- **Moving the plugin into a subfolder.** The same layout change, paid by every
  consumer, to solve one consumer's gitlink.
- **Removing the gitlink.** The memory mount is a consumer's own working
  environment, not the release's to take away.

A branch carrying only the shipped paths is the remaining shape. The directory
follows a branch, and a marketplace `url` source takes a `ref`, so the entry
points at `dist` and the plugin folder the directory sees has no gitlink in it.

## Why an allowlist

`dist.include` at the repo root lists the paths that ship, one per line. A
denylist ships every new dev file silently: a `plans/` directory, a scratch
note, a fixture added next month reaches the directory the day it is committed.
An allowlist inverts the failure. A forgotten path is missing from the plugin,
which `claude plugin validate --strict` and the plugin's own use show at once,
and a listed path that matches nothing is refused.

The file is read from the release commit's tree, never the worktree, so what
ships is what was committed. `dist.include` itself ships only when it lists
itself. A plugin without the file is not opted in, and nothing in the release or
the sync changes for it.

### The line rules

A path is literal. One per line, relative to the plugin root: the repo root, or
the directory `PLUGIN_DEV_PLUGIN_ROOT` names, whose contents then sit at the
dist tree's root. A trailing `/` is stripped; blank lines and lines starting
with `#` are skipped. Refused, naming the line:

- an absolute path, a `..` component, a `.` component, an empty component, and a
  `.git` component;
- a leading or trailing blank;
- `*`, `?`, `[`, `]` and a backslash, the set `dogfood.sh` already refuses for
  rsync, so one file means one thing to both consumers of it;
- a carriage return, because a CRLF file would carry `\r` into every path and
  every line would then match nothing, which reads as a missing-path refusal on
  all of them. The file is refused whole, naming the cause.

A refused line is not matched against the tree, so it yields one refusal.

### The plugin directory is re-rooted

A plugin whose directory is not the repo root (this repo's `plugin-dev/`, named
by `PLUGIN_DEV_PLUGIN_ROOT`) lists paths relative to that directory, and the
tree is built from the directory's subtree, so its contents sit at the `dist`
tree's root, which is what a consumer's `git subtree` copies and what the
Anthropic directory reads as the plugin folder. The list itself stays at the
repo root beside `dist.validate-allow` and the `build` recipe, because they
describe the repo's release, not the plugin's files. A directory with no
`.claude-plugin/plugin.json` in the commit is refused, naming the setting.

## Why plumbing

`dist.sh tree` reads `git ls-tree -r -l -z` of the release commit, keeps the
entries equal to or under a listed path, and feeds them to
`git update-index -z --index-info` on a temporary `GIT_INDEX_FILE`, then
`write-tree`. No checkout, no worktree, no branch switch, and the user's index
and working tree are never touched, with or without a build. Everything is
NUL-delimited and pathspecs are literal (`GIT_LITERAL_PATHSPECS=1`), so a path
with a space or a newline survives; a `git archive | tar` round trip or a
`rsync` into a scratch repo would have touched the filesystem and its quoting
instead.

The tree is checked, not trusted. Refused: a listed path matching nothing; a
gitlink or symlink anywhere in the result, because the gitlink is what the
directory refuses and a symlink can point outside the plugin; no
`.claude-plugin/plugin.json`; a `plugin.json` that is not JSON.

Warnings, stderr and exit 0, each saying the plugin goes to directory review
rather than that it is blocked: more than 512 files; a file over 256 KiB that is
not a font or an image; a root `README.md` under 40 words; no `LICENSE*` at the
root and no `license` in `plugin.json`. They warn and never refuse, because they
are the toolkit's reading of what draws review rather than the directory's
published rule. They are computed on the result tree only.

## A `build` recipe runs in a copy of the commit

A plugin that generates files it ships, copies of shared modules for hosts that
let a skill reach nothing outside its own directory, would otherwise commit the
copies, which are noise in every diff and review. Its root `justfile` can
instead name a recipe `build`, a name that follows `precommit` and `prerelease`
and adds no file. Rejected: a file naming a command, which the toolkit would
have to parse, and an executable `dist.build`, one more file at the root. The
build runs only for a plugin with a `dist.include` and a public `build`; without
either, the tree, the messages and the exit status are what they are without
this section.

Detection reads the justfile in the copy's own root, under any name and letter
case `just` accepts for one, and never a parent's: the justfile is named to
`just`, which would otherwise search upward. `build` is matched as a whole word
of `just --summary`, so `build-docs` and a module's `x::build` do not count, and
a `[private]` recipe or an alias named `build`, which the summary omits, does
not either. A root with no justfile needs no `just`: `dist_has_build` answers
"no" before it looks for the program, so the one code path checks the commit out
and asks, with no separate root listing to keep in step. A justfile `just`
cannot parse, two justfiles, or `just` missing from PATH is refused, never read
as "no build", since the plugin would ship without the files it asked for.

The commit's files are checked out twice through a temporary index, so neither
the caller's index nor its worktree is read or written. Each copy is the work
tree of its own checkout, because git reads `.gitattributes` from the work tree
before the index: the commit's `.gitattributes` apply, never the worktree's.
Git's own configuration, `.git/info/attributes` and `core.autocrlf` included,
still applies. A submodule is an empty directory, and there is no `.git`. The
build runs in one copy with `just build`, no arguments. The variables git names
as repository-local are unset for it, and `GIT_LITERAL_PATHSPECS` too: inside a
pre-commit hook an inherited `GIT_INDEX_FILE` would send a git command in the
build to the real repository. `GIT_CEILING_DIRECTORIES` names the copy's parent,
since a `TMPDIR` inside the plugin's worktree would otherwise let git walk up
from the copy into the caller's `.git`. The build's stdout goes to stderr, since
this command's stdout is a sha. A non-zero exit refuses.

Only paths listed in `dist.include`, read from the commit before the build runs,
are taken, so a build that edits the list changes nothing. The result is the
commit's entries with the build's changes over them. The execute bit is read
from the file's mode, not `[ -x ]`, which is false for every file on a noexec
`TMPDIR`. The second copy, never built in, shows what the build changed: a file
whose bytes and execute bit equal their twin there keeps the commit's blob and
mode, a file the build added or changed is stored as the bytes it wrote
(`git hash-object -w --no-filters`, taken even when git ignores it), and one it
deleted is dropped. Re-adding the whole copy would give neither a stable sha nor
the gitlink check: attributes such as `eol=crlf` rewrite blobs nobody touched,
and an empty submodule directory vanishes. A build that writes nothing therefore
yields the tree of the commit without the recipe. A symlink, a gitlink, or
anything that is not a file or a directory under a listed path is refused by
name, whoever made it. Every check after it, including "matches nothing in
<commit>", the manifest, `check-refs --tree` and the warnings, judges the
result.

The build has no git history and nothing git ignores, such as `.venv`, and
`just` evaluates top-level assignments when it runs a recipe, so a justfile with
a top-level git backtick fails in the copy, loudly. Whatever the build leaves
under a listed path ships, by-products such as a `__pycache__` included; the
recipe has to avoid or remove them. Two checkouts and a build cost a release and
a resume once per tree they build.

## Validation runs before the bump and again before the first push

`claude plugin validate --strict` runs on the tree extracted with `git archive`
twice. The release pre-flight validates `HEAD` before the bump, so a failure
there leaves no commit and no tag. The release commit changes `.version` in
`plugin.json` and takes the root `TASK.md` and `TODO.md` as they are on disk, so
the shipped tree differs from the one validated in that string, and in those two
files only where `dist.include` lists them. So `prepare_dist` builds and
validates the release commit's own tree on every release and every resume, after
the tag is cut and before `main` is moved or anything is pushed, and `push_dist`
publishes that result without building again. Validating inside `push_dist`,
after `main` and the tag are public, would leave a failure that neither a resume
nor another release can clear.

`--strict` fails on warnings the runtime tolerates, and some describe a venue a
plugin does not publish to: a plugin shipping `bin/` draws "claude.ai refuses a
plugin with files in its bin/ folder", which Claude Code loads regardless. A
root `dist.validate-allow`, beside `dist.include` and never shipped, lists the
paths of the warnings a plugin accepts. It is read from the commit validated,
`HEAD` in the pre-flight and the release commit in `prepare_dist`, because the
extracted tree holds no root files and a resume may run with `HEAD` past the
release commit. With the file, `dist.sh validate` reads
`claude plugin validate --strict --json` with `jq` and passes a failure whose
report holds no error and at least one warning, each under a listed path,
printing each one it accepts; without it, the plain `--strict` run is unchanged
and `jq` is not needed. Matching is on the warning's path alone, exact, because
the message wording changes across Claude Code versions and its `code` is null.
The list is per plugin rather than toolkit-wide, so a plugin that does publish
to claude.ai still sees the warning fail its release. An entry matching no
warning passes and is printed as stale: a later Claude Code may drop or rename a
warning's path, and the leftover entry must not block a release. The residual:
an entry accepts every warning whose path equals it, from whichever file the
validator reports it in. A path names a field, not a file (`description`,
`frontmatter`, `hooks`), so an entry listed for one file's warning also accepts
the same path's warnings from every manifest, skill, agent, command and hook
file.

A refused tree, a failed validation or a dist commit that cannot be made, in
release mode with `HEAD` still at the release commit, puts the repository back
as it was before the bump, so the same command runs again, gate included: the
tag is deleted, `git reset --soft` takes the branch to the previous commit, the
manifests are restored as `rollback_bump` restores them, and `TASK.md` and
`TODO.md` leave the index. The reset is soft because a mixed one would unstage a
`memory` pointer the release commit took, and the next run, which does not stage
it, would release without it. A first release made no commit, so only its tag
goes. A fix commit under a moved tag is rejected: it ships without the release
gate. With `HEAD` elsewhere nothing is undone and the error says so. A resume
undoes nothing, since commits may sit on the release and `main` or the tag may
be public; its hint names `just resume-release`. A failed read of origin is no
refusal: it keeps the commit and the tag and names the resume.

The dist pre-flight is its own step after `release_preflight`, because
`release_preflight` returns early on a first release, and the first release is
the one that creates `dist`. Opt-in without `claude` on PATH is refused there,
before anything is done, rather than released unvalidated.

A resume never rebuilds a `dist` already on origin: the tip whose subject names
the release commit is taken as it stands, with no build and no validation.

`validate` is no evidence that a marketplace field is honoured: it passed an
entry carrying a misspelled `reff`. The release test pins `ref`, and the
marketplace reference is the evidence that the directory follows it.

## The dist commit names its source

The dist commit's message is `dist v<version> from <full source sha>`. Author
and committer name, email and date are copied from the source commit, and the
parent is origin's `dist` tip, none for the first release. A resume does not
rebuild the commit and compare: the subject alone tells it what an interrupted
run pushed.

"Already landed" is detected from the tip's subject: a tip reading
`dist v$V from <the tag's commit>` is this release's, taken as it stands. A tip
that is anything else is built on, as the parent. The subject suffices without
comparing trees: it names the tag's full commit sha, and the tree is built from
that commit's own `dist.include` and files, so only a commit forging the subject
by hand could carry a different tree. The branch is pushed as
`<sha>:refs/heads/dist` without force, so a rejected push is a divergence to
look at and is never retried by overwriting. The release commit is never rebuilt
to match: the dist commit follows the source, not the reverse.

`dist-v<version>` is a lightweight tag at the dist commit, local and on origin.
The branch tip moves; the tag names one release's tree. A local or origin tag at
another sha is refused and never moved, and both are probed before the branch is
pushed, so a conflicting tag leaves `dist` unpushed rather than ahead of a tag
that cannot follow it. `main` and the release tag may already be on origin.

## The manual ships, the design does not

A shipped README needs somewhere to send a user for the long form, and a plugin
has design material it does not want in front of users or in the directory's
review. Listing `docs` to satisfy a README link would ship the design with it;
leaving the link dangles it in the `dist` tree, which `check-refs` refuses. So
the two are kept in different directories by role: `manual/` holds what a user
reads, is listed in `dist.include` and is linked relatively, and `docs/` holds
design and rationale, is never listed, and is reached from the README by one
absolute URL in a Development line, which `check-refs` skips as a scheme link.
One URL keeps the README from becoming an index of unshipped pages that would
each need an exemption.

The convention is a recommendation in the manual, not a check: a plugin that
lists `docs` ships its design and nothing refuses it, since only the plugin
knows which of its pages are meant to ship. The toolkit applies it to itself.
Its chapters moved from `plugin-dev/docs/` to `plugin-dev/manual/`, which the
consumer's tree shows as `plugin-dev/manual/`, so the shipped directory is named
for what it holds and the repo's own `docs/` stays the design.

## When the script is missing

`release.sh` and `dogfood.sh sync` both refuse when `dist.include` exists and
`dist.sh` is not vendored beside them. A toolkit older than the file would
otherwise release or sync without the allowlist the plugin asked for, and ship
what the list leaves out. A plugin without `dist.include` never looks for the
script.

## Bounds accepted

**Whether the portal accepts `dist` before its first push is untested.** The
first release creates the branch before anyone points the directory at it.

**The warnings are a proxy.** A plugin can pass them and still be reviewed, or
trip one and pass.
