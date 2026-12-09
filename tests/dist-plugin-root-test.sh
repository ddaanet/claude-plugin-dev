#!/usr/bin/env bash
# End-to-end test of plugin-dev/dist.sh with PLUGIN_DEV_PLUGIN_ROOT naming a
# subdirectory plugin, against real git repos in a temp dir. dist.include stays
# at the repo root; the paths it lists are relative to the plugin root.
#
# Scope: tree holds the plugin root's listed contents at its own root, the
# root's same-named files left out; a trailing slash on the setting; `.` and
# unset give today's tree; a path only the repo root holds matches nothing; a
# root naming no manifest refuses naming the setting; a build recipe at the
# repo root whose output under the plugin root ships; paths checks the listed
# paths under the plugin root, in the root and in a build's copy.
#
# Usage: bash tests/dist-plugin-root-test.sh   (run from repo root)
set -euo pipefail

# When run as this repo's own pre-commit hook, the enclosing `git commit`
# leaks GIT_DIR/GIT_INDEX_FILE/etc. into this process's environment. Every
# git command below targets a synthetic fixture repo, never this repo, so it
# is always safe to drop them here.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)
# Each run sets the setting itself; an inherited one must not reach the rest.
unset PLUGIN_DEV_PLUGIN_ROOT

unset CDPATH   # else `cd` may echo its target into a $(cd … && pwd) capture
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
dist="$repo_root/plugin-dev/dist.sh"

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
    # $1=haystack $2=needle $3=label : a fixed string, matched line by line.
    # A here-string, never a pipe: under pipefail grep -q exits on its first
    # match, the writer can take SIGPIPE, and the pipeline reports failure.
    if ! grep -qF -- "$2" <<<"$1"; then
        fail "$3: output did not contain '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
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

# words <n>: n words on one line.
words() {
    printf 'word %.0s' $(seq 1 "$1")
    printf '\n'
}

# mk_repo: a fresh sandbox with a repo $repo, its path holding a space, whose
# plugin lives in "$repo/sub dir" (manifest, 50-word README, LICENSE, a
# skill). The repo root holds its own README, LICENSE and tests/, which must
# not ship, and dist.include, listing paths under the plugin root.
mk_repo() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dist-plugin-root.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    repo="$sandbox/re po"
    plugin="$repo/sub dir"
    mkdir -p "$plugin/.claude-plugin" "$plugin/skills/demo" "$repo/tests"
    git -C "$repo" init -q
    printf '{"name":"fixture","version":"1.0.0"}\n' > "$plugin/.claude-plugin/plugin.json"
    words 50 > "$plugin/README.md"
    printf 'MIT License\n' > "$plugin/LICENSE"
    printf '# demo skill\n' > "$plugin/skills/demo/SKILL.md"
    printf 'the repo root readme\n' > "$repo/README.md"
    printf 'root license\n' > "$repo/LICENSE"
    printf 'test\n' > "$repo/tests/t.sh"
    printf '%s\n' .claude-plugin skills README.md LICENSE > "$repo/dist.include"
}

# commit_fixture: commit everything in $repo; sets $src to the commit's sha.
commit_fixture() {
    git -C "$repo" add -A -f
    git -C "$repo" -c user.name=fixture -c user.email=fixture@example.invalid \
        -c commit.gpgsign=false commit -q --allow-empty -m fixture
    src="$(git -C "$repo" rev-parse HEAD)"
}

# run_dist <setting> <args...>: run the script from $repo with
# PLUGIN_DEV_PLUGIN_ROOT set to <setting>, or unset when <setting> is "-".
# Sets $rc, $out (stdout, NULs shown as '|') and $err (stderr).
run_dist() {
    local setting="$1"
    shift
    rc=0
    if [ "$setting" = "-" ]; then
        (cd "$repo" && bash "$dist" "$@" >"$sandbox/stdout" 2>"$sandbox/stderr") || rc=$?
    else
        (cd "$repo" && PLUGIN_DEV_PLUGIN_ROOT="$setting" bash "$dist" "$@" \
            >"$sandbox/stdout" 2>"$sandbox/stderr") || rc=$?
    fi
    out="$(tr '\0' '|' < "$sandbox/stdout")"
    err="$(cat "$sandbox/stderr")"
}

# expect_tree_files <label> <name...>: $out is a tree whose files are exactly
# the names given, compared NUL-delimited in sorted order.
expect_tree_files() {
    local label="$1" want got
    shift
    assert_eq "$rc" "0" "$label: exit code"
    want="$(printf '%s\0' "$@" | LC_ALL=C sort -z | tr '\0' '|')"
    got="$(git -C "$repo" ls-tree -r --name-only -z "$out" 2>/dev/null \
        | LC_ALL=C sort -z | tr '\0' '|' || true)"
    assert_eq "$got" "$want" "$label: files of the built tree"
}

echo "=== tree: the plugin root's listed contents sit at the tree's root ==="
mk_repo
commit_fixture
run_dist "sub dir" tree "$src"
expect_tree_files "plugin-root tree" \
    .claude-plugin/plugin.json LICENSE README.md skills/demo/SKILL.md
assert_eq "$(git -C "$repo" rev-parse "$out:README.md" 2>/dev/null || true)" \
    "$(git -C "$repo" rev-parse "$src:sub dir/README.md")" \
    "plugin-root tree: README.md is the plugin root's, not the repo root's"
tree_sub="$out"
run_dist "sub dir/" tree "$src"
assert_eq "$out" "$tree_sub" "plugin-root tree: a trailing slash names the same root"

echo "=== tree: . and unset build today's tree ==="
mk_repo
mkdir -p "$repo/.claude-plugin" "$repo/skills/x"
printf '{"name":"root","version":"1.0.0"}\n' > "$repo/.claude-plugin/plugin.json"
printf 'x\n' > "$repo/skills/x/SKILL.md"
commit_fixture
run_dist - tree "$src"
expect_tree_files "unset tree" .claude-plugin/plugin.json LICENSE README.md skills/x/SKILL.md
tree_unset="$out"
run_dist . tree "$src"
assert_eq "$out" "$tree_unset" "a setting of . builds the unset tree"

echo "=== tree: a path only the repo root holds matches nothing ==="
mk_repo
printf '%s\n' .claude-plugin tests > "$repo/dist.include"
commit_fixture
run_dist "sub dir" tree "$src"
assert_eq "$rc" "1" "root-only path exit code"
assert_eq "$out" "" "root-only path stdout"
assert_contains "$err" "dist: dist.include lists 'tests', which matches nothing in $src" \
    "root-only path refused"

echo "=== tree: a root naming no manifest refuses, naming the setting ==="
mk_repo
mkdir -p "$repo/empty"
printf 'x\n' > "$repo/empty/README.md"
commit_fixture
run_dist empty tree "$src"
assert_eq "$rc" "1" "no-manifest root exit code"
assert_eq "$out" "" "no-manifest root stdout"
assert_eq "$err" "dist: PLUGIN_DEV_PLUGIN_ROOT=empty names no directory with a .claude-plugin/plugin.json in $src" \
    "no-manifest root: one line naming the setting"

echo "=== tree: a build at the repo root ships what it writes under the plugin root ==="
mk_repo
printf 'build:\n\t@printf gen > "sub dir/skills/demo/gen.md"\n\t@printf no > root-gen.md\n' > "$repo/justfile"
printf '%s\n' .claude-plugin skills README.md LICENSE root-gen.md > "$repo/dist.include"
printf 'root-gen\n' > "$plugin/root-gen.md"
commit_fixture
run_dist "sub dir" tree "$src"
expect_tree_files "plugin-root build" \
    .claude-plugin/plugin.json LICENSE README.md root-gen.md skills/demo/SKILL.md skills/demo/gen.md
assert_eq "$(git -C "$repo" cat-file blob "$out:skills/demo/gen.md" 2>/dev/null || true)" "gen" \
    "plugin-root build: the generated file holds the build's bytes"
assert_eq "$(git -C "$repo" cat-file blob "$out:root-gen.md" 2>/dev/null || true)" "root-gen" \
    "plugin-root build: a file the build writes at the repo root does not ship"

echo "=== paths: listed paths are checked under the plugin root ==="
mk_repo
run_dist "sub dir" paths "$repo"
assert_eq "$rc" "0" "plugin-root paths exit code"
assert_eq "$out" ".claude-plugin|skills|README.md|LICENSE|" "plugin-root paths list"
printf '%s\n' skills tests > "$repo/dist.include"
run_dist "sub dir" paths "$repo"
assert_eq "$rc" "1" "plugin-root paths root-only exit code"
assert_eq "$err" "dist: dist.include lists 'tests', which matches nothing in $plugin" \
    "plugin-root paths: a root-only path is refused, naming the plugin root"
mkdir -p "$sandbox/copy/sub dir/skills" "$sandbox/copy/tests"
printf '%s\n' skills > "$repo/dist.include"
run_dist "sub dir" paths "$repo" "$sandbox/copy"
assert_eq "$rc" "0" "plugin-root paths in a copy exit code"
printf '%s\n' tests > "$repo/dist.include"
run_dist "sub dir" paths "$repo" "$sandbox/copy"
assert_eq "$rc" "1" "plugin-root paths in a copy, root-only exit code"
assert_contains "$err" "dist: dist.include lists 'tests', which matches nothing in the build of $repo" \
    "plugin-root paths in a copy: the copy's root-only path is refused"

if [ "$failures" -ne 0 ]; then
    printf '\n%d dist plugin-root assertion(s) failed\n' "$failures" >&2
    exit 1
fi
echo "dist plugin-root ok"
