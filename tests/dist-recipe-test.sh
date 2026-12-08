#!/usr/bin/env bash
# End-to-end test of the build step in plugin-dev/dist.sh tree, against real git
# repos in a temp dir. A plugin with a dist.include and a public `build` recipe
# has the recipe run in a temporary copy of the commit's files, and the tree is
# the commit's entries with what the build added, changed or deleted over them.
#
# Scope: what the build adds, changes and deletes under a listed path, a result
# with no change equal to the tree without the recipe (a CRLF and an LF blob
# under eol=crlf included), attributes read from the commit and never from the
# caller's worktree, a run from a subdirectory or a linked worktree, the refusals (symlink, gitlink, failing build, unparsable
# justfile, no just, nothing matched), recipes that must not run, stdout kept to
# the sha, git's variables kept out of the build, no scratch left, and the
# interface of dist_has_build and dist_run_build in dist-build.sh.
#
# Usage: bash tests/dist-recipe-test.sh   (run from repo root)
set -euo pipefail

# When run as this repo's own pre-commit hook, the enclosing `git commit`
# leaks GIT_DIR/GIT_INDEX_FILE/etc. into this process's environment. Every
# git command below targets a synthetic fixture repo, never this repo, so it
# is always safe to drop them here.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)

unset CDPATH   # else `cd` may echo its target into a $(cd … && pwd) capture
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
dist="$repo_root/plugin-dev/dist.sh"
dist_build="$repo_root/plugin-dev/dist-build.sh"

# Keep the host's git identity and config out of the fixtures.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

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
    # $1=haystack $2=needle $3=label : a fixed string. A here-string, never a
    # pipe: under pipefail grep -q exits on its first match and the writer can
    # take SIGPIPE.
    if ! grep -qF -- "$2" <<<"$1"; then
        fail "$3: output did not contain '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
    fi
}
assert_not_contains() {
    if grep -qF -- "$2" <<<"$1"; then
        fail "$3: output unexpectedly contained '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
    fi
}
assert_absent() {
    # $1=path $2=label
    if [[ -e "$1" || -L "$1" ]]; then fail "$2: '$1' exists"; fi
}

sandboxes=()
cleanup() {
    local s
    for s in "${sandboxes[@]:-}"; do
        [ -n "$s" ] && rm -rf "$s"
    done
}
trap cleanup EXIT

# mk_repo: a fresh sandbox with a plugin repo $repo whose own path holds a space,
# its manifest, a 50-word README, a LICENSE and one skill, a dist.include
# listing them, and no commit yet. $sandbox/tmp is the TMPDIR of every run.
mk_repo() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dist-recipe.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    repo="$sandbox/plug in"
    ran="$sandbox/ran"
    gitlinks=()
    path_override=""
    extra_env=()
    mkdir -p "$repo/.claude-plugin" "$repo/skills/demo" "$sandbox/tmp"
    git -C "$repo" init -q
    printf '{"name":"fixture","version":"1.0.0"}\n' > "$repo/.claude-plugin/plugin.json"
    printf 'word %.0s' $(seq 1 50) > "$repo/README.md"
    printf 'MIT License\n' > "$repo/LICENSE"
    printf '# demo skill\n' > "$repo/skills/demo/SKILL.md"
    set_include .claude-plugin skills README.md LICENSE
}

# set_include <lines...>: write dist.include, one argument per line, raw.
set_include() {
    printf '%s\n' "$@" > "$repo/dist.include"
}

# set_build <lines...>: a justfile whose build recipe runs each argument as a
# quiet shell line, so just echoes nothing of its own to stderr.
set_build() {
    { printf 'build:\n'; printf '\t@%s\n' "$@"; } > "$repo/justfile"
}

# commit_fixture: commit everything in $repo, force-adding, plus the gitlinks
# named in $gitlinks. Sets $src to the commit's full sha.
commit_fixture() {
    local p
    git -C "$repo" add -A -f
    for p in ${gitlinks[@]+"${gitlinks[@]}"}; do
        git -C "$repo" update-index --add --cacheinfo \
            "160000,1111111111111111111111111111111111111111,$p"
    done
    commit_staged
}

# commit_staged: commit what is staged, allowing an empty commit; sets $src.
commit_staged() {
    git -C "$repo" -c commit.gpgsign=false -c user.name=f -c user.email=f@example.invalid \
        commit -q --allow-empty -m fixture
    src="$(git -C "$repo" rev-parse HEAD)"
}

# run_dist <args...>: run the script from $repo with $sandbox/tmp as TMPDIR, PATH
# $path_override when set, and $extra_env (NAME=value words) added. Sets $rc,
# $out (stdout) and $err (stderr).
run_dist() {
    local guard=()
    if command -v timeout >/dev/null; then guard=(timeout 60); fi
    rc=0
    (cd "$repo" && env TMPDIR="$sandbox/tmp" PATH="${path_override:-$PATH}" \
        ${extra_env[@]+"${extra_env[@]}"} \
        ${guard[@]+"${guard[@]}"} bash "$dist" "$@" \
        >"$sandbox/stdout" 2>"$sandbox/stderr") || rc=$?
    out="$(cat "$sandbox/stdout")"
    err="$(cat "$sandbox/stderr")"
}

# tree_files <tree>: the tree's files as '|'-joined names in sorted order.
tree_files() {
    git -C "$repo" ls-tree -r --name-only -z "$1" | LC_ALL=C sort -z | tr '\0' '|'
}

# expect_files <label> <name...>: $out is a tree of exactly these files.
expect_files() {
    local label="$1" want
    shift
    assert_eq "$rc" "0" "$label: exit code"
    want="$(printf '%s\0' "$@" | LC_ALL=C sort -z | tr '\0' '|')"
    assert_eq "$(tree_files "$out" 2>/dev/null || true)" "$want" "$label: files"
}

# expect_refusal <label> <needle>: exit 1, one dist: line naming <needle>, and
# nothing on stdout.
expect_refusal() {
    assert_eq "$rc" "1" "$1: exit code"
    assert_eq "$out" "" "$1: stdout is empty"
    assert_eq "$(grep -vc '^dist:' <<<"$err" || true)" "0" "$1: only dist: lines"
    assert_contains "$err" "$2" "$1: stderr names the offender"
}

# blob_hex <tree> <path>: the blob's bytes as hex.
blob_hex() {
    git -C "$repo" cat-file blob "$1:$2" 2>/dev/null | od -An -tx1 | tr -d ' \n' || true
}

# mode_of <tree> <path>: the entry's mode.
mode_of() {
    git -C "$repo" ls-tree -z "$1" -- "$2" 2>/dev/null | cut -d' ' -f1 || true
}

base=(.claude-plugin/plugin.json LICENSE README.md skills/demo/SKILL.md)

echo "=== a generated file under a listed path ships, an unlisted one does not ==="
mk_repo
printf 'skills/demo/ignored.md\n' > "$repo/.gitignore"
printf '*.dat text eol=crlf\n' > "$repo/.gitattributes"
printf 'old\n' > "$repo/skills/demo/old.md"
set_include .claude-plugin skills README.md LICENSE bin 'extra dir/f g.txt'
set_build 'printf gen > skills/demo/gen.md' \
    'printf ig > skills/demo/ignored.md' \
    'mkdir -p bin "skills/gen dir" "extra dir" out' \
    "printf '#!/bin/sh\\n' > bin/tool && chmod +x bin/tool" \
    'printf x > "skills/gen dir/f g.txt"' \
    'printf x > "extra dir/f g.txt"' \
    "printf x > \"\$(printf 'skills/nl\\nname.md')\"" \
    "printf 'a\\r\\nb\\r\\n' > skills/demo/gen.dat" \
    'printf out > out/o.txt'
commit_fixture
run_dist tree "$src"
expect_files "generated" "${base[@]}" skills/demo/old.md skills/demo/gen.md \
    skills/demo/ignored.md bin/tool 'skills/gen dir/f g.txt' 'extra dir/f g.txt' \
    $'skills/nl\nname.md' skills/demo/gen.dat
assert_eq "$(mode_of "$out" bin/tool)" "100755" "generated: the execute bit is kept"
assert_eq "$(mode_of "$out" skills/demo/gen.md)" "100644" "generated: a plain file is 100644"
assert_eq "$(blob_hex "$out" skills/demo/gen.dat)" "610d0a620d0a" "generated: no attribute applies to the bytes written"
assert_eq "$err" "" "generated: nothing on stderr"

echo "=== a changed and a deleted file ==="
mk_repo
printf 'old\n' > "$repo/skills/demo/old.md"
set_build 'printf changed > skills/demo/SKILL.md' 'rm skills/demo/old.md'
commit_fixture
run_dist tree "$src"
expect_files "changed and deleted" "${base[@]}"
assert_eq "$(blob_hex "$out" skills/demo/SKILL.md)" "$(printf changed | od -An -tx1 | tr -d ' \n')" "changed: the file's new bytes"

echo "=== a build that writes nothing gives the tree of the commit without the recipe ==="
mk_repo
printf 'a\r\nb\r\n' > "$repo/skills/demo/crlf.txt"
printf 'a\nb\n' > "$repo/skills/demo/lf.txt"
commit_fixture
printf '*.txt text eol=crlf\n' > "$repo/.gitattributes"
git -C "$repo" add .gitattributes
commit_staged
run_dist tree "$src"
plain_tree="$out"
assert_eq "$(blob_hex "$plain_tree" skills/demo/crlf.txt)" "610d0a620d0a" "no-op: fixture holds a CRLF blob"
set_build 'true'
git -C "$repo" add justfile
commit_staged
run_dist tree "$src"
assert_eq "$rc" "0" "no-op: exit code"
assert_eq "$out" "$plain_tree" "no-op: same tree sha, the CRLF and LF blobs under eol=crlf untouched"
assert_eq "$err" "" "no-op: nothing on stderr"

echo "=== attributes come from the commit, at any depth, from any directory ==="
mk_repo
mkdir -p "$repo/shared/sub"
printf 'a\n' > "$repo/shared/a.txt"
printf 'b\n' > "$repo/shared/sub/b.txt"
git -C "$repo" config core.safecrlf false
printf '*.txt text eol=crlf\n' > "$repo/shared/sub/.gitattributes"
set_build 'cp shared/a.txt shared/sub/b.txt skills/demo/'
commit_fixture
run_dist tree "$src"
clean_tree="$out"
assert_eq "$(blob_hex "$out" skills/demo/a.txt)" "610a" "attributes: none on a.txt"
assert_eq "$(blob_hex "$out" skills/demo/b.txt)" "620d0a" "attributes: the commit's nested file applies"
top="$repo"
git -C "$top" worktree add -q --detach "$sandbox/linked" "$src"
for repo in "$top/skills" "$sandbox/linked"; do
    run_dist tree "$src"
    assert_eq "$out" "$clean_tree" "attributes: same sha from ${repo#"$sandbox"/}"
done
repo="$top"
printf '*.txt text eol=crlf\n' > "$repo/.gitattributes"
printf '*.txt -text\n' > "$repo/shared/sub/.gitattributes"
run_dist tree "$src"
assert_eq "$out" "$clean_tree" "attributes: uncommitted ones do not change the sha"
assert_eq "$(blob_hex "$out" skills/demo/a.txt)" "610a" "attributes: an uncommitted one does not change the bytes"

echo "=== a generated symlink and a committed gitlink are refused ==="
mk_repo
set_build 'ln -s ../README.md skills/demo/link.md'
commit_fixture
run_dist tree "$src"
expect_refusal "generated symlink" "skills/demo/link.md"
mk_repo
gitlinks=(skills/vendored)
set_build 'true'
commit_fixture
run_dist tree "$src"
expect_refusal "committed gitlink" "skills/vendored"

echo "=== a build that edits dist.include changes nothing ==="
mk_repo
set_build "printf '.claude-plugin\\n' > dist.include"
commit_fixture
run_dist tree "$src"
expect_files "dist.include edit" "${base[@]}"

echo "=== a listed path only the build creates passes; one it does not create is refused ==="
mk_repo
set_include .claude-plugin skills README.md LICENSE gen
set_build 'mkdir gen && printf x > gen/f'
commit_fixture
run_dist tree "$src"
expect_files "only generated" "${base[@]}" gen/f
set_include .claude-plugin skills README.md LICENSE nothere
commit_fixture
run_dist tree "$src"
expect_refusal "nothing matched, after the build" "matches nothing in $src"

echo "=== a failing build, an unparsable justfile and a missing just are refused ==="
mk_repo
set_build 'exit 3'
commit_fixture
run_dist tree "$src"
assert_eq "$rc" "1" "failing build: exit code"
assert_eq "$out" "" "failing build: stdout is empty"
assert_contains "$err" "dist: the build (just build) failed with status 3" "failing build: dist: line names the build and its status"
set_build 'echo from-build >&2' 'exit 3'
commit_fixture
run_dist tree "$src"
assert_eq "$rc" "1" "failing build with output: exit code"
assert_contains "$err" "from-build" "failing build: its own output is kept"
mk_repo
printf 'recipes\n' > "$repo/justfile"
commit_fixture
run_dist tree "$src"
expect_refusal "unparsable justfile" "justfile"
mk_repo
set_build 'true'
commit_fixture
mkdir "$sandbox/nojust"
for c in bash git jq tr mktemp rm mkdir cat dirname find sort cmp wc sed grep head tail cut od env timeout awk uniq basename; do
    if p="$(command -v "$c")"; then ln -s "$p" "$sandbox/nojust/$c"; fi
done
path_override="$sandbox/nojust"
run_dist tree "$src"
expect_refusal "no just on PATH" "just"
git -C "$repo" rm -q -f justfile
commit_fixture
run_dist tree "$src"
assert_eq "$rc" "0" "no justfile and no just: exit code"
expect_files "no justfile and no just" "${base[@]}"

echo "=== a recipe that must not run does not ==="
mk_repo
{ printf '[private]\nbuild:\n\t@touch "%s"\n' "$ran"; } > "$repo/justfile"
commit_fixture
run_dist tree "$src"
assert_absent "$ran" "private build"
expect_files "private build" "${base[@]}"
mk_repo
{ printf 'build-docs:\n\t@touch "%s"\n' "$ran"; } > "$repo/justfile"
printf 'build:\n\t@touch "%s"\n' "$ran" > "$sandbox/tmp/justfile"
commit_fixture
run_dist tree "$src"
assert_absent "$ran" "build-docs, and a parent's build"
expect_files "build-docs" "${base[@]}"
mk_repo
printf 'mod x\n' > "$repo/justfile"
printf 'build:\n\t@touch "%s"\n' "$ran" > "$repo/x.just"
commit_fixture
run_dist tree "$src"
assert_absent "$ran" "a module's build"
expect_files "module build" "${base[@]}"

echo "=== stdout is the sha alone ==="
mk_repo
set_build 'echo to-stdout' 'printf gen > skills/demo/gen.md'
commit_fixture
run_dist tree "$src"
assert_eq "$rc" "0" "stdout: exit code"
assert_eq "$out" "$(git -C "$repo" rev-parse "$out^{tree}")" "stdout: the sha and nothing else"
assert_contains "$err" "to-stdout" "stdout: the build's output went to stderr"

echo "=== git's variables do not reach the build ==="
mk_repo
set_build "git add -A . >/dev/null 2>&1 || true" \
    "if git rev-parse --git-dir >/dev/null 2>&1; then touch \"$ran\"; fi"
commit_fixture
GIT_INDEX_FILE="$sandbox/callerindex" git -C "$repo" read-tree HEAD
cp "$sandbox/callerindex" "$sandbox/callerindex.before"
extra_env=("GIT_DIR=$repo/.git" "GIT_INDEX_FILE=$sandbox/callerindex")
run_dist tree "$src"
assert_eq "$rc" "0" "git variables: exit code"
assert_absent "$ran" "git variables: the build reached a repository"
cmp -s "$sandbox/callerindex" "$sandbox/callerindex.before" || fail "git variables: the caller's index changed"

echo "=== the caller's index and worktree stay as they were; no scratch is left ==="
mk_repo
set_build 'printf gen > skills/demo/gen.md'
commit_fixture
printf 'staged\n' > "$repo/staged.txt"
git -C "$repo" add staged.txt
printf 'dirty\n' >> "$repo/README.md"
printf 'untracked\n' > "$repo/untracked.txt"
cp "$repo/.git/index" "$sandbox/index.before"
status_before="$(git -C "$repo" status --porcelain=v1 -z | tr '\0' '|')"
run_dist tree "$src"
assert_eq "$rc" "0" "untouched: exit code"
cmp -s "$repo/.git/index" "$sandbox/index.before" || fail "untouched: the index changed"
assert_eq "$(git -C "$repo" status --porcelain=v1 -z | tr '\0' '|')" "$status_before" "untouched: status"
assert_absent "$repo/skills/demo/gen.md" "untouched: the worktree gained the generated file"
assert_eq "$(ls -A "$sandbox/tmp")" "" "untouched: no scratch directory after a build"
set_build 'exit 1'
commit_fixture
run_dist tree "$src"
assert_eq "$rc" "1" "untouched: failing build exit code"
assert_eq "$(ls -A "$sandbox/tmp")" "" "untouched: no scratch directory after a refusal"

echo "=== dist_has_build and dist_run_build ==="
mk_repo
probe() {
    # $1=dir: the answer inside an if, then the shell's own status
    rc=0
    out="$(bash -c 'set -euo pipefail; dist_prefix=probe; work="$3"; source "$1"
        if dist_has_build "$2"; then echo yes; else echo no; fi; echo reached' _ "$dist_build" "$1" "$sandbox" \
        2>"$sandbox/stderr")" || rc=$?
    err="$(cat "$sandbox/stderr")"
}
d="$sandbox/d one"
mkdir -p "$d/child"
printf 'build:\n\t@true\n' > "$d/justfile"
probe "$d"
assert_eq "$out" $'yes\nreached' "a build recipe: yes"
probe "$d/child"
assert_eq "$out" $'no\nreached' "no justfile of its own, a parent has a build: no"
for name in .justfile JUSTFILE; do
    mkdir "$sandbox/n$name"
    printf 'build:\n\t@true\n' > "$sandbox/n$name/$name"
    probe "$sandbox/n$name"
    assert_eq "$out" $'yes\nreached' "$name is a justfile: yes"
done
printf 'build-docs:\n\t@true\n' > "$d/justfile"
probe "$d"
assert_eq "$out" $'no\nreached' "build-docs: no"
printf 'mod x\n' > "$d/justfile"
printf 'build:\n\t@true\n' > "$d/x.just"
probe "$d"
assert_eq "$out" $'no\nreached' "a module's x::build: no"
printf 'recipes\n' > "$d/justfile"
probe "$d"
assert_eq "$out" "" "unparsable: not a yes, not a no, and the shell ended"
assert_eq "$rc" "1" "unparsable: exit status"
assert_contains "$err" "probe: " "unparsable: the caller's prefix"
printf 'build:\n\t@true\n' > "$d/justfile"
printf 'build:\n\t@true\n' > "$d/.justfile"
probe "$d"
assert_eq "$out" "" "two justfiles: refused"
assert_eq "$rc" "1" "two justfiles: exit status"
rc=0
bash -c 'set -euo pipefail; dist_prefix=probe; source "$1"; printf "build:\n\t@echo hi\n\t@exit 4\n" > "$2/justfile"
    rm "$2/.justfile"; dist_run_build "$2"; echo reached' _ "$dist_build" "$d" >"$sandbox/stdout" 2>"$sandbox/stderr" || rc=$?
assert_eq "$rc" "1" "dist_run_build: a failing build exits 1"
assert_eq "$(cat "$sandbox/stdout")" "" "dist_run_build: stdout stays empty"
assert_contains "$(cat "$sandbox/stderr")" "hi" "dist_run_build: its stdout went to stderr"
assert_contains "$(cat "$sandbox/stderr")" "probe: " "dist_run_build: the caller's prefix"

echo "=== a relative TMPDIR gives the tree of the default one ==="
mk_repo
set_build 'printf gen > skills/demo/gen.md'
commit_fixture
run_dist tree "$src"
default_tree="$out"
mkdir "$repo/rel"
extra_env=("TMPDIR=rel")
run_dist tree "$src"
assert_eq "$rc" "0" "relative TMPDIR: exit code"
assert_eq "$out" "$default_tree" "relative TMPDIR: the tree has the generated files"

echo "=== a git command in the build finds no repository, TMPDIR inside the worktree ==="
mk_repo
printf 'inside/\n' > "$repo/.gitignore"
set_build "if git rev-parse --show-toplevel >/dev/null 2>&1; then touch \"$ran\"; fi"
commit_fixture
mkdir "$repo/inside"
extra_env=("TMPDIR=$repo/inside")
run_dist tree "$src"
assert_eq "$rc" "0" "ceiling: exit code"
assert_absent "$ran" "ceiling: the build found the caller's repository"

echo "=== the execute bit survives a noexec TMPDIR ==="
noexec_dir=""
for d in /run/lock /dev/shm; do
    if [ -d "$d" ] && [ -w "$d" ] && mount | grep -E " on $d .*[(,]noexec[,)]" >/dev/null; then
        noexec_dir="$d"
        break
    fi
done
if [ -z "$noexec_dir" ]; then
    echo "SKIP: no writable noexec mount (/run/lock, /dev/shm) to test the execute bit on"
else
    mk_repo
    set_build 'mkdir -p bin' "printf '#!/bin/sh\\n' > bin/tool && chmod 755 bin/tool"
    set_include .claude-plugin skills README.md LICENSE bin
    commit_fixture
    noexec_tmp="$(mktemp -d "$noexec_dir/dist-recipe.XXXXXX")"
    sandboxes+=("$noexec_tmp")
    extra_env=("TMPDIR=$noexec_tmp")
    run_dist tree "$src"
    assert_eq "$rc" "0" "noexec: exit code"
    assert_eq "$(mode_of "$out" bin/tool)" "100755" "noexec: the execute bit is kept"
fi

if [[ "$failures" -ne 0 ]]; then
    printf '\n%d assertion(s) failed\n' "$failures" >&2
    exit 1
fi
echo "all passed"
