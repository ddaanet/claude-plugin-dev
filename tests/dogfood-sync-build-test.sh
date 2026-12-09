#!/usr/bin/env bash
# End-to-end test of plugin-dev/dogfood.sh sync for a plugin whose justfile has a
# build recipe: the working tree is copied to a scratch directory, built there,
# and the paths dist.include lists are synced from that copy. Each scenario
# builds a consumer fixture and runs the script as a consumer would, from its
# vendored spot at plugin-dev/dogfood.sh, with a build recipe that records what
# it saw outside the copy ($SNAP, $SNAP_PWD, $MARKER).
#
# Scope: what the build sees, what the sync takes from it, what a refused build
# leaves alone, and a plugin that has no build or no dist.include. Its siblings
# dogfood-sync-{copy,nested,allowlist,refusal}-test.sh cover the sync without a
# build. A shim rsync on PATH logs each call, so "nothing is copied to a scratch
# directory" is counted, not inferred.
#
# Usage: bash tests/dogfood-sync-build-test.sh   (run from repo root)
# shellcheck disable=SC2016  # recipe lines are justfile text: $SNAP expands in just's shell
set -euo pipefail

# When run as this repo's own pre-commit hook, the enclosing `git commit`
# leaks GIT_DIR/GIT_INDEX_FILE/etc. into this process's environment. Every
# git command below targets a synthetic fixture repo via `-C`, never this
# repo, so it's always safe to drop them here.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)

unset CDPATH   # else `cd` may echo its target into the $(cd … && pwd) capture below
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

failures=0
fail() {
    printf 'FAIL: %s\n' "$1" >&2
    failures=$((failures + 1))
}
assert_eq() {
    # $1=actual $2=expected $3=label
    if [[ "$1" != "$2" ]]; then
        fail "$3: expected '$2', got '$1'"
    fi
}
assert_contains() {
    # $1=haystack $2=needle $3=label
    # Residual bound: the needle is a grep BRE matched line by line --
    # a metacharacter in it is live, and a needle that spans a newline
    # can never match.
    # A here-string, never a pipe: under pipefail grep -q exits on its first
    # match, the writer can take SIGPIPE, and the pipeline reports failure.
    if ! grep -q -- "$2" <<<"$1"; then
        fail "$3: output did not contain '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
    fi
}
assert_file() {
    # $1=path $2=label : a regular file, not a link
    if [[ ! -f "$1" || -L "$1" ]]; then
        fail "$2: '$1' is not a regular file"
    fi
}
assert_absent() {
    # $1=path $2=label : neither a file, a directory nor a dangling link
    if [[ -e "$1" || -L "$1" ]]; then
        fail "$2: '$1' exists"
    fi
}
assert_content() {
    # $1=path $2=expected content (one line) $3=label
    if [[ ! -f "$1" ]]; then
        fail "$3: '$1' is not a file"
    else
        assert_eq "$(cat "$1")" "$2" "$3"
    fi
}

sandboxes=()
cleanup() {
    local s
    for s in "${sandboxes[@]:-}"; do
        [ -n "$s" ] && rm -rf "$s"
    done
}
trap cleanup EXIT

real_rsync="$(command -v rsync)" || { echo "rsync is not on PATH" >&2; exit 1; }

# make_consumer: a consumer fixture in a fresh sandbox, with dist.sh vendored
# beside dogfood.sh and an allowlist naming the manifest and skills/. Sets
# $sandbox (physical spelling) and $consumer, whose own path holds a space. An
# ignored skills/demo/cache.log, an unlisted other/x.md and a justfile with no
# build recipe are committed or ignored as the scenario needs; set_build adds
# the recipe. A shim rsync logs one line per call to $sandbox/rsync.log.
make_consumer() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dogfood-sync-build.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    consumer="$sandbox/my consumer"
    mkdir -p "$consumer/.claude-plugin" "$consumer/skills/demo" "$consumer/plugin-dev" \
        "$consumer/other" "$sandbox/tmp" "$sandbox/shim"
    git -C "$consumer" init -q
    printf '{"name":"fixture","version":"1.0.0"}\n' > "$consumer/.claude-plugin/plugin.json"
    printf '/dist/plugin/\n*.gen\ncache.log\n' > "$consumer/.gitignore"
    printf '# demo skill\n' > "$consumer/skills/demo/SKILL.md"
    printf 'unlisted\n' > "$consumer/other/x.md"
    printf 'noise\n' > "$consumer/skills/demo/cache.log"
    printf '.claude-plugin\nskills\n' > "$consumer/dist.include"
    printf 'other:\n    @true\n' > "$consumer/justfile"
    cp "$repo_root/plugin-dev/dogfood.sh" "$consumer/plugin-dev/dogfood.sh"
    cp "$repo_root/plugin-dev/dist-build.sh" "$consumer/plugin-dev/dist-build.sh"
    cp "$repo_root/plugin-dev/plugin-root.sh" "$consumer/plugin-dev/plugin-root.sh"
    cp "$repo_root/plugin-dev/dogfood-sync.sh" "$consumer/plugin-dev/dogfood-sync.sh"
    cp "$repo_root/plugin-dev/dist.sh" "$consumer/plugin-dev/dist.sh"
    printf '#!/bin/sh\nprintf "call\\n" >> "%s/rsync.log"\nexec "%s" "$@"\n' \
        "$sandbox" "$real_rsync" > "$sandbox/shim/rsync"
    chmod +x "$sandbox/shim/rsync"
    : > "$sandbox/rsync.log"
    commit_all
}

# commit_all: track everything not ignored in $consumer.
commit_all() {
    git -C "$consumer" add -A
    git -C "$consumer" \
        -c user.name=fixture -c user.email=fixture@example.invalid \
        -c commit.gpgsign=false \
        commit -q --allow-empty -m fixture
}

# set_build <line...>: the consumer's justfile, one build recipe whose body is
# the given lines, each run by its own shell in the copy's root and none echoed
# by just, so a run that must print nothing can be checked.
set_build() {
    local line
    {
        printf 'build:\n'
        for line in "$@"; do printf '    @%s\n' "$line"; done
    } > "$consumer/justfile"
}

# run_dogfood <args...>: run the vendored script with the cwd at $sandbox, the
# scratch directory under $sandbox/tmp, and the shim rsync first on PATH. The
# recipe reads $SNAP, $SNAP_PWD and $MARKER. Sets $rc, $out and $err.
run_dogfood() {
    mkdir -p "$sandbox/elsewhere"
    local errfile="$sandbox/stderr"
    local guard=()
    if command -v timeout >/dev/null; then guard=(timeout 60); fi
    set +e
    out="$(cd "$sandbox" && CLAUDE_PROJECT_DIR="$sandbox/elsewhere" TMPDIR="$sandbox/tmp" \
        PATH="$sandbox/shim:$PATH" SNAP="$sandbox/snap" SNAP_PWD="$sandbox/snap.pwd" \
        MARKER="$sandbox/marker" \
        ${guard[@]+"${guard[@]}"} bash "$consumer/plugin-dev/dogfood.sh" "$@" 2>"$errfile")"
    rc=$?
    set -e
    err="$(cat "$errfile")"
}

# tree_state <dir>: every path under <dir> with its bytes, for a before/after
# comparison.
tree_state() {
    (cd "$1" && find . -print0 | LC_ALL=C sort -z | xargs -0 -I{} sh -c \
        'if [ -f "$1" ]; then printf "%s %s\n" "$1" "$(cksum < "$1")"; else printf "%s\n" "$1"; fi' _ {})
}

# assert_no_scratch <label>: the scratch directory dogfood.sh made is gone.
assert_no_scratch() {
    assert_eq "$(ls -A "$sandbox/tmp")" "" "$1: no scratch directory is left"
}

echo "=== a build runs in a copy that holds the edits and leaves out ignored paths ==="
make_consumer
set_build 'test ! -e skills/demo/cache.log' \
    'echo building' \
    "printf 'generated\\n' > skills/demo/out.gen" \
    "printf 'unlisted\\n' > other/gen.md" \
    "printf 'rebuilt\\n' > skills/demo/cache.log" \
    'cp -R . "$SNAP"' \
    'pwd -P > "$SNAP_PWD"'
commit_all
printf 'edited\n' > "$consumer/skills/demo/SKILL.md"
printf 'fresh\n' > "$consumer/skills/demo/new.md"
mkdir -p "$consumer/dist/plugin/skills"
printf 'stale\n' > "$consumer/dist/plugin/skills/stale.md"
before_tree="$(tree_state "$consumer" | grep -Ev '^\./(dist|\.git/)' || true)"
before_status="$(git -C "$consumer" status --porcelain)"
run_dogfood sync
assert_eq "$rc" "0" "build: exit code (the copy held no ignored file when the build started)"
assert_eq "$out" "" "build: the build's stdout is not the sync's"
assert_contains "$err" "building" "build: the build's stdout reaches stderr"
assert_content "$sandbox/snap/skills/demo/SKILL.md" "edited" "build: the copy holds an uncommitted edit"
assert_content "$sandbox/snap/skills/demo/new.md" "fresh" "build: the copy holds an untracked file"
assert_file "$sandbox/snap/other/x.md" "build: the copy holds an unlisted file"
assert_content "$sandbox/snap/skills/demo/cache.log" "rebuilt" "build: the build writes the ignored file the copy left out"
assert_absent "$sandbox/snap/dist/plugin" "build: the copy leaves out dist/plugin/"
assert_eq "$(find "$sandbox/snap" -name .git | wc -l | tr -d ' ')" "0" "build: the copy holds no .git"
assert_contains "$(cat "$sandbox/snap.pwd" 2>/dev/null || true)" "^$sandbox/tmp/dogfood\\..*/copy\$" \
    "build: the recipe ran in a scratch copy, not the worktree"
assert_content "$consumer/dist/plugin/skills/demo/SKILL.md" "edited" "build: the edit is synced"
assert_content "$consumer/dist/plugin/skills/demo/new.md" "fresh" "build: the untracked file is synced"
assert_content "$consumer/dist/plugin/skills/demo/out.gen" "generated" "build: a generated file git ignores is synced"
assert_absent "$consumer/dist/plugin/other" "build: a generated file outside the listed paths is not synced"
assert_content "$consumer/dist/plugin/skills/demo/cache.log" "rebuilt" "build: a file the build writes over an ignored worktree file is synced as built"
assert_absent "$consumer/dist/plugin/skills/stale.md" "build: a stale file leaves the copy"
assert_absent "$consumer/skills/demo/out.gen" "build: the worktree gains no generated file"
assert_absent "$consumer/other/gen.md" "build: the worktree gains no unlisted generated file"
assert_eq "$(tree_state "$consumer" | grep -Ev '^\./(dist|\.git/)' || true)" "$before_tree" "build: the worktree is unchanged"
assert_eq "$(git -C "$consumer" status --porcelain)" "$before_status" "build: git status is unchanged"
assert_eq "$(wc -l < "$sandbox/rsync.log" | tr -d ' ')" "2" "build: rsync ran for the copy and for the sync"
assert_no_scratch "build"

echo "=== a listed path only the build creates, with a space ==="
make_consumer
printf '.claude-plugin\nskills\ngen dir\nmade.md\n' > "$consumer/dist.include"
set_build 'mkdir -p "gen dir"' \
    "printf 'spaced\\n' > \"gen dir/a file.md\"" \
    "printf 'made\\n' > made.md"
commit_all
run_dogfood sync
assert_eq "$rc" "0" "created path: exit code"
assert_eq "$err" "" "created path: prints nothing on stderr"
assert_content "$consumer/dist/plugin/gen dir/a file.md" "spaced" "created path: a generated file under a spaced directory is synced"
assert_content "$consumer/dist/plugin/made.md" "made" "created path: a generated listed file is synced"
assert_absent "$consumer/made.md" "created path: the worktree gains nothing"
assert_file "$consumer/dist/plugin/skills/demo/SKILL.md" "created path: the rest of the list is synced"

echo "=== a listed path that matches nothing, even after the build, is refused ==="
make_consumer
printf '.claude-plugin\nskills\nmissing.md\ngone.md\n' > "$consumer/dist.include"
printf 'doomed\n' > "$consumer/gone.md"
set_build "printf 'x\\n' > skills/demo/other.md" 'rm gone.md'
commit_all
mkdir -p "$consumer/dist/plugin"
printf 'old\n' > "$consumer/dist/plugin/keep.md"
before="$(tree_state "$consumer/dist")"
run_dogfood sync
assert_eq "$rc" "1" "missing path: exit code"
assert_contains "$err" "dist: dist.include lists 'missing.md', which matches nothing" "missing path: the refusal names the path"
assert_contains "$err" "dist: dist.include lists 'gone.md', which matches nothing" "missing path: a listed path the build deleted is refused"
assert_eq "$(tree_state "$consumer/dist")" "$before" "missing path: dist/plugin/ is untouched"
assert_no_scratch "missing path"

echo "=== a failed build leaves an existing dist/plugin/ untouched ==="
make_consumer
set_build 'echo partial' "printf 'x\\n' > skills/demo/out.gen" 'false'
commit_all
mkdir -p "$consumer/dist/plugin/skills"
printf 'old\n' > "$consumer/dist/plugin/skills/old.md"
before="$(tree_state "$consumer/dist")"
run_dogfood sync
assert_eq "$rc" "1" "failed build: exit code"
assert_eq "$out" "" "failed build: nothing on stdout"
assert_contains "$err" "dogfood: the build (just build) failed" "failed build: the refusal names the build"
assert_eq "$(tree_state "$consumer/dist")" "$before" "failed build: dist/plugin/ is untouched"
assert_absent "$consumer/skills/demo/out.gen" "failed build: the worktree gains nothing"
assert_no_scratch "failed build"

echo "=== a failed build on a first sync creates no dist/ ==="
make_consumer
set_build 'false'
commit_all
run_dogfood sync
assert_eq "$rc" "1" "failed first build: exit code"
assert_absent "$consumer/dist" "failed first build: dist/ is not created"
assert_no_scratch "failed first build"

echo "=== a file the build deletes is gone from an existing dist/plugin/ ==="
make_consumer
printf 'old\n' > "$consumer/skills/demo/old.md"
commit_all
run_dogfood sync
assert_file "$consumer/dist/plugin/skills/demo/old.md" "deleted by the build: the first sync copies it"
set_build 'rm skills/demo/old.md'
commit_all
run_dogfood sync
assert_eq "$rc" "0" "deleted by the build: exit code"
assert_absent "$consumer/dist/plugin/skills/demo/old.md" "deleted by the build: the file leaves dist/plugin/"
assert_file "$consumer/dist/plugin/skills/demo/SKILL.md" "deleted by the build: the rest stays"
assert_file "$consumer/skills/demo/old.md" "deleted by the build: the worktree keeps the file"

echo "=== a generated file of the same size and mtime is synced by content ==="
make_consumer
printf 'one\n' > "$consumer/other/in"
set_build 'cp other/in skills/demo/out.md' 'touch -t 200001010000 skills/demo/out.md'
commit_all
run_dogfood sync
assert_content "$consumer/dist/plugin/skills/demo/out.md" "one" "fixed mtime: the first sync"
printf 'two\n' > "$consumer/other/in"
run_dogfood sync
assert_eq "$rc" "0" "fixed mtime: exit code"
assert_content "$consumer/dist/plugin/skills/demo/out.md" "two" "fixed mtime: the new content is synced"

echo "=== an ignored name the listing refuses stops the sync before the build ==="
make_consumer
set_build 'touch "$MARKER"'
commit_all
printf 'x\n' > "$consumer/skills/demo/odd[1].gen"
mkdir -p "$consumer/dist/plugin"
printf 'old\n' > "$consumer/dist/plugin/keep.md"
before="$(tree_state "$consumer/dist")"
run_dogfood sync
assert_eq "$rc" "1" "refused listing: exit code"
assert_contains "$err" "dogfood: ignored entry 'skills/demo/odd\[1\].gen' holds a pattern character" "refused listing: the refusal names the path"
assert_absent "$sandbox/marker" "refused listing: the build did not run"
assert_eq "$(tree_state "$consumer/dist")" "$before" "refused listing: dist/plugin/ is untouched"
assert_no_scratch "refused listing"

# fixture_git: git isolated from the user's config, file transport allowed.
fixture_git() {
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git \
        -c user.name=fixture -c user.email=fixture@example.invalid \
        -c commit.gpgsign=false -c protocol.file.allow=always "$@"
}

# add_submodule: a submodule sub/ in $consumer, listed in dist.include, holding a
# tracked tool.md and an ignored build/out.bin, and a build that snapshots the
# copy into $SNAP.
add_submodule() {
    fixture_git init -q "$sandbox/sub-src"
    printf '/build/\n' > "$sandbox/sub-src/.gitignore"
    printf 'tracked\n' > "$sandbox/sub-src/tool.md"
    fixture_git -C "$sandbox/sub-src" add -A
    fixture_git -C "$sandbox/sub-src" commit -q -m sub
    fixture_git -C "$consumer" submodule add -q "$sandbox/sub-src" sub
    mkdir "$consumer/sub/build"
    printf 'noise\n' > "$consumer/sub/build/out.bin"
    printf '.claude-plugin\nskills\nsub\n' > "$consumer/dist.include"
    set_build 'cp -R . "$SNAP"'
    commit_all
}

echo "=== an ignored file inside a submodule is not copied, its tracked files are ==="
make_consumer
add_submodule
run_dogfood sync
assert_eq "$rc" "0" "submodule: exit code"
assert_content "$sandbox/snap/sub/tool.md" "tracked" "submodule: the copy holds the submodule's file"
assert_absent "$sandbox/snap/sub/build" "submodule: the copy leaves out the submodule's ignored path"
assert_eq "$(find "$sandbox/snap" -name .git | wc -l | tr -d ' ')" "0" "submodule: the copy holds no .git"
assert_content "$consumer/dist/plugin/sub/tool.md" "tracked" "submodule: the submodule's file is synced"
assert_absent "$consumer/dist/plugin/sub/build" "submodule: its ignored path is not synced"

echo "=== an inherited GIT_INDEX_FILE does not change what the copy holds ==="
# A foreign, empty index, as a pre-commit hook of another repository leaves in
# the environment: read as the consumer's, it lists no submodule to descend into.
make_consumer
add_submodule
GIT_INDEX_FILE="$sandbox/foreign.index" fixture_git -C "$consumer" read-tree --empty
before_status="$(git -C "$consumer" status --porcelain)"
GIT_INDEX_FILE="$sandbox/foreign.index" run_dogfood sync
assert_eq "$rc" "0" "inherited index: exit code"
assert_absent "$sandbox/snap/sub/build" "inherited index: the copy leaves out the submodule's ignored path"
assert_content "$sandbox/snap/sub/tool.md" "tracked" "inherited index: the copy holds the submodule's file"
assert_content "$consumer/dist/plugin/sub/tool.md" "tracked" "inherited index: the submodule's file is synced"
assert_absent "$consumer/dist/plugin/sub/build" "inherited index: its ignored path is not synced"
assert_eq "$(git -C "$consumer" status --porcelain)" "$before_status" "inherited index: the consumer's own index is unchanged"
assert_no_scratch "inherited index"

echo "=== a build that rewrites dist.include does not change what is synced ==="
make_consumer
set_build "printf 'other\\n' > dist.include"
commit_all
run_dogfood sync
assert_eq "$rc" "0" "rewritten list: exit code"
assert_file "$consumer/dist/plugin/skills/demo/SKILL.md" "rewritten list: the list read from the source is synced"
assert_absent "$consumer/dist/plugin/other" "rewritten list: the build's list is not"
assert_content "$consumer/dist.include" "$(printf '.claude-plugin\nskills')" "rewritten list: the worktree's list is untouched"

echo "=== a justfile that does not parse is refused before dist/ is touched ==="
make_consumer
printf 'build: {{{\n' > "$consumer/justfile"
commit_all
run_dogfood sync
assert_eq "$rc" "1" "unparsable: exit code"
assert_contains "$err" "dogfood: justfile does not parse" "unparsable: the refusal says so"
assert_absent "$consumer/dist" "unparsable: dist/ is not created"
assert_no_scratch "unparsable"

echo "=== a plugin with a build and no dist.include does not run it ==="
make_consumer
rm "$consumer/dist.include"
set_build 'touch "$MARKER"'
commit_all
run_dogfood sync
assert_eq "$rc" "0" "no dist.include: exit code"
assert_eq "$err" "" "no dist.include: prints nothing on stderr"
assert_absent "$sandbox/marker" "no dist.include: the build did not run"
assert_file "$consumer/dist/plugin/other/x.md" "no dist.include: the whole tree is synced"
assert_eq "$(wc -l < "$sandbox/rsync.log" | tr -d ' ')" "1" "no dist.include: rsync ran once"

echo "=== a plugin with no build recipe is synced without a copy ==="
make_consumer
printf 'build-docs:\n    touch "$MARKER"\n' > "$consumer/justfile"
commit_all
run_dogfood sync
assert_eq "$rc" "0" "no build: exit code"
assert_eq "$err" "" "no build: prints nothing on stderr"
assert_absent "$sandbox/marker" "no build: build-docs is not the build"
assert_file "$consumer/dist/plugin/skills/demo/SKILL.md" "no build: the listed paths are synced"
assert_absent "$consumer/dist/plugin/other" "no build: the unlisted path is left out"
assert_eq "$(wc -l < "$sandbox/rsync.log" | tr -d ' ')" "1" "no build: rsync ran once, nothing was copied"
assert_no_scratch "no build"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall dogfood sync build scenarios passed\n'
