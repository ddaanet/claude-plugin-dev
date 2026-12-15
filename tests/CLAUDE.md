# Test suites

The suites `just precommit` runs under `tests/` (every `*-test.sh`, by glob;
this file only describes them), and what each covers.

`version-guard-{decision,wording,git}-test.sh`, `check-version-test.sh`, the
eighteen `release-*-test.sh` suites that split `release.sh`'s consumer flow by
scenario group (`release-core`, `-resume-push`, `-resume-hint`, `-tree`,
`-tree-submodule`, `-handoff` (the root `TASK.md` and `TODO.md` the release
commit takes, staged-only, `git rm`'d, ignored or unmerged, and a staging
failure rolled back), `-first`, `-lost-tag`, `-push-route`, `-tags`,
`-rollback`, `-pipefail`, `-hint-size`, and the five that release from `dev`:
`-branch`, `-branch-resume`, `-branch-moved`, `-branch-moved-dev`, `-worktree`
(main held by another worktree refuses before any commit or tag)),
`release-plugin-root-test.sh` (`PLUGIN_DEV_PLUGIN_ROOT=sub`: the subdirectory
manifest bumped, tagged and compared by `check-version.sh`, and a root naming no
manifest refused naming the setting), `release-core-root-skip-test.sh` (which
runs the `release-core` suite under a stub `id` printing 0, to pin its root
guard), `release-dist-{publish,resume,refusal,optin}-test.sh` (`release.sh`
publishing the `dist` branch), `release-dist-prepush-test.sh` (the
build-and-validate step before the first push: a validation that fails on the
release commit, a refused tree or a failed dist commit undoes the commit and
tag, from `main`, `dev` and on a first release; a resume undoes nothing; a
landed `dist` validates nothing), `release-dist-plugin-root-test.sh`
(`PLUGIN_DEV_PLUGIN_ROOT=sub`: the `dist` branch holds `sub`'s listed files at
its root, validated there, and a listed path only the repo root holds refused
before any commit), `release-dist-allow-test.sh` (`dist.validate-allow` honoured
at both validations, read from `HEAD` in the pre-flight and from the release
commit on a resume whose `HEAD` added or removed it),
`release-manifests{,-bump}-test.sh` (`release.manifests`: the check's refusals;
the extras bumped with the manifest, rolled back with it, and resume on a tag
over mismatched ones), `update-plugin-dev-test.sh`,
`update-plugin-dev-memory-test.sh` (a moved gitlore memory pointer, unstaged,
staged, behind, diverged or beside dirt in the store, left as it was and out of
the merge; a failed pull leaving it staged; any other tracked change,
staged-then-reverted included, refused), `run-bats-test.sh` (the quiet runner,
against a stub `bats`), `gates-{sentinel,guards,inputs,hash}-test.sh`
(`gates.just`'s cache, its guards, the files it hashes and the re-hash after a
formatter, driven through real `just` recipes in a fixture consumer),
`install-vendor-test.sh` (`install.sh`'s vendoring and its refusals, the
justfile import, `.claude/settings.json` left as it was, present or absent, and
the next steps a first install and a re-run each print),
`install-memory-test.sh` (a moved gitlore memory pointer, unstaged or staged,
installed past and left as it was; any other tracked change refused),
`dist-tree-test.sh` (every file under `plugin-dev/` covered by the root
`dist.include`, the migration-note filenames, execute bits, no gitlink),
`hooks-json-test.sh` (the plugin's `hooks/hooks.json`: exactly the three hooks,
every command quoting `"${CLAUDE_PLUGIN_ROOT}"`, every script it names shipped),
`dist-{build,refusal,warning,subcommands}-test.sh` (`dist.sh`'s allowlist, tree
build, refusals, warnings and other subcommands), `dist-plugin-root-test.sh`
(`dist.sh tree` and `paths` with `PLUGIN_DEV_PLUGIN_ROOT`: the plugin root's
listed contents at the tree's root, `.` and unset alike, a root-only path
matching nothing, a root with no manifest refused naming the setting, a build at
the repo root), `dist-validate-allow-test.sh`
(`dist.sh validate <tree> <commit>` against a stub `claude` printing a JSON
report: listed warnings accepted and printed, an unlisted one or an error
refused with the human report, a stale entry named, the file read from the
commit and not the worktree, CRLF and `jq` refusals), `dist-recipe-test.sh`
(`dist.sh tree` with a `build` recipe: what it adds, changes and deletes, a
build that writes nothing giving the tree of the commit without the recipe, the
commit's `.gitattributes` applied whatever the worktree holds, from a
subdirectory and a linked worktree too, the refusals, recipes that must not run,
git's variables kept from the build, no scratch left, and `dist_has_build` and
`dist_run_build` through an `if`), `check-refs-{syntax,scan,shipped}-test.sh`
(`check-refs.sh`: what a reference is, which files are read and exempt, `plans/`
always skipped, and the shipped check), `check-refs-build-test.sh`
(`check-refs.sh` with a `build` recipe: a listed path only the build creates,
listed files read and targeted as the build left them, unlisted ones as the
working tree has them, a failing build, no build for `--shipped` or a private
recipe, no scratch left, and a real pre-commit hook in a repo with a submodule,
under `git commit` and `-a`), `check-size-{scope,exempt,report}-test.sh`
(`check-size.sh`: which files are counted (including `linguist-generated`
files), the `size.exempt` refusals, and the report, caps and counts),
`check-modes-test.sh` (`check-modes.sh`, run from a copy in a fixture
`plugin-dev/`: a `#!` file at 644 is refused with `mode-lost`, the hint's chmod
clears it, which files are read, and the sign-off count),
`check-frontmatter-{block,fields,scope,interpreter}-test.sh`
(`check-frontmatter.sh`, against fixture plugin repos and the venv's real
PyYAML: the block refusals, the `description` and `name` refusals (a skill's
`name` is its directory's, an agent's is required and need not match its file, a
command's optional), which files are read and the sign-off counts, and the
interpreter resolution, `.venv/bin/python3` before PATH, and the refusal when
neither imports PyYAML), `doc-sync-test.sh` (the install/update command blocks
shared by the two READMEs, and
[docs/toolkit-layout.md](../docs/toolkit-layout.md) against `plugin-dev/`'s
actual contents, and the `plugin-dev/` paths the root [CLAUDE.md](../CLAUDE.md)
names), `citation-test.sh` (refuses a `<script>.sh:<line>` citation into a file
outside `plans/`), `mktemp-template-test.sh` (refuses a `mktemp` call with no
template in `*.sh`, `*.just` and justfiles), `whitespace-test.sh` (the
`whitespace` recipe, against a fixture repo), `format-docs-test.sh` (the
`format-docs` recipe, against a fixture repo and a stub rumdl: what it
restages), the `dogfood.sh` suites
(`dogfood-sync-{copy,nested,allowlist,refusal}-test.sh`,
`dogfood-sync-build-test.sh` (`sync` with a `build` recipe: the scratch copy
holds the edits and leaves out ignored paths, the build's files are synced
though git ignores them, the worktree gains nothing, a failed build or an
unparsable justfile leaves `dist/` untouched, an inherited `GIT_INDEX_FILE` in a
repo with a submodule, and no copy for a plugin without a `build`),
`dogfood-sync-plugin-root-test.sh` (`sync` with `PLUGIN_DEV_PLUGIN_ROOT`: the
plugin root's files at the copy's root, its ignored files left out,
`dist.include` paths and a root build's output under it, a root with no manifest
or a root-only listed path refused), `dogfood-pre-tool-{paths,jq}-test.sh` and
`dogfood-session-{start,warn}-test.sh`, which run the hook modes from a copy
outside the fixture with the cwd elsewhere and `CLAUDE_PROJECT_DIR` naming it,
and cover the fallback to the cwd and the silence in a project with no manifest,
`jq` missing or not), `dogfood-hooks-plugin-root-test.sh` (the same hook modes
with the root justfile defining `PLUGIN_DEV_PLUGIN_ROOT`: the manifest gate and
the source path under the subdirectory, silence without the definition and an
environment value ignored) and `dogfood-launcher-{exec,path,bin}-test.sh` (the
`bin/claude` shim).
