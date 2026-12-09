# Extra manifests in the release

How `release.manifests` lets the release bump a plugin's second manifest with
`plugin.json`. Part of [the release flow](release-flow.md); the conclusions
these arguments support are listed in [../design.md](../design.md).

## Extra manifests move with `plugin.json`

A plugin that ships a second surface beside the Claude Code one (a port with its
own manifest and no marketplace entry) keeps a `.version` in that file too, and
the tag has to carry both at one version. A plugin opts in with a root file,
`release.manifests`: one path per line, relative to the repo root even when
`PLUGIN_DEV_PLUGIN_ROOT` names a subdirectory plugin, read literally (no globs,
no comments), blank lines skipped. Absent, every step below is a no-op and
nothing else about the release changes.

The release bumps them, because only the release knows the tier. It writes the
new version into each listed file through `jq`, as it does for `plugin.json`,
and stages them in the one release commit it tags, so no tag carries manifests
at different versions. `version-guard.sh` still guards only `plugin.json`; the
extras change through the release alone.

One check, `extra_manifests_check` in `release-manifests.sh`, runs before any
side effect: after `release_preflight` and before `branch_preflight` and the
bump. It reads the list and each file from the commit with `git cat-file`, never
from disk, so the working tree cannot disagree with what is tagged: HEAD in a
release, the tag's commit in a resume. It reports every problem, each on a
`release.manifests:` line, before it refuses:

- a path not in canonical form (a leading `/`, an empty, `.` or `..` component,
  a trailing `/`);
- the main manifest itself, or a path listed twice;
- a path that is not a regular file in the commit;
- a file that is not exactly one JSON object or whose `.version` is not a
  non-empty string;
- a `.version` unequal to `plugin.json`'s, the line naming the file, both
  versions and the file it was compared with.

The comparison is a single equality against the manifest's version as it stands.
That one rule covers the first release, which tags HEAD and writes nothing, so
each extra must already match, and the ordinary one, where the manifests are
equal between releases. A plugin whose extras drifted is refused with the
mismatch named, and syncs them by hand once; after that the release keeps them
equal.

Rejected alternatives, both from the first consumer:

- **A wrapper recipe** that bumps the extra manifest, commits, then calls
  `just release <tier>`. A direct `just release` bypasses it, and that path
  still tags the extra one release behind: `prerelease` passes because the
  manifests are equal before the bump.
- **A `prerelease` step that does the bump.** `release` calls `prerelease` with
  no arguments, so it never sees the tier.

Keeping the hand bump one tier ahead and a gate that accepts "equal or one
ahead" is ruled out for the same reason: it tags mismatched manifests when the
hand bump's tier differs from the release's, and a forgotten bump passes the
gate and shows only on the next commit, which then needs a sync commit after the
tag.

A failed manifest write or release commit rolls the extras back with
`plugin.json`, in the worktree and the index, through literal pathspecs, so a
path with a space or a glob character is restored as written. The accepted paths
are held in a global array filled by a `read` loop, not `mapfile`, which bash
3.2 lacks.

**Resume refuses rather than finishes.** The release commit stages every extra
with `plugin.json`, so a tag whose commit lists a manifest at another version
names a commit no release made, typically a hand re-tag. Writing the version
into it now would commit something the tag does not point at, and publishing
would push a tree that differs from the one tagged. The resume runs the same
check on the tag's commit with the tag's version, after `resume_preflight` and
before the dist step or any push, and refuses with `nothing was done` and a hint
naming that commit. A tag whose commit has no `release.manifests` checks
nothing, so a release cut before a plugin opted in still resumes.

**Residual bound.** A path holding a newline cannot be listed, because the list
is line-delimited and read by line; the reader's comment says so. The check
guards the release flow, not the filesystem: it reads the repository's objects,
so a symlink or submodule entry at a listed path is refused as not a regular
file.
