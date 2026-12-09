#!/usr/bin/env bash
# End-to-end test of plugin-dev/dogfood.sh sync with PLUGIN_DEV_PLUGIN_ROOT
# naming a subdirectory plugin, against real git repos in a temp dir. The copy
# at <root>/dist/plugin/ holds the plugin root's contents at its own root.
#
# Scope: the plugin root's files copied and the repo root's left out; ignored
# files inside the plugin root left out; a trailing slash and `.`; dist.include
# at the repo root listing paths under the plugin root; a build recipe at the
# repo root whose ignored output under the plugin root is synced; a root naming
# no manifest and a listed path only the repo root holds refused, dist/
# untouched.
#
# Usage: bash tests/dogfood-sync-plugin-root-test.sh   (run from repo root)
set -euo pipefail

# When run as this repo's own pre-commit hook, the enclosing `git commit`
# leaks GIT_DIR/GIT_INDEX_FILE/etc. into this process's environment. Every
# git command below targets a synthetic fixture repo via `-C`, never this
# repo, so it's always safe to drop them here.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)
# Each run sets the setting itself; an inherited one must not reach the rest.
unset PLUGIN_DEV_PLUGIN_ROOT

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

sandboxes=()
cleanup() {
    local s
    for s in "${sandboxes[@]:-}"; do
        [ -n "$s" ] && rm -rf "$s"
    done
}
trap cleanup EXIT

# make_consumer: a consumer fixture in a fresh sandbox whose plugin lives in
# "$consumer/sub dir", the consumer's own path holding a space. The repo root
# holds no manifest, a README and tests/ of its own, and the vendored scripts.
make_consumer() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dogfood-sync-plugin-root.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    consumer="$sandbox/my consumer"
    plugin="$consumer/sub dir"
    mkdir -p "$plugin/.claude-plugin" "$plugin/skills/demo" "$consumer/plugin-dev" "$consumer/tests"
    git -C "$consumer" init -q
    printf '{"name":"fixture","version":"1.0.0"}\n' > "$plugin/.claude-plugin/plugin.json"
    printf '/dist/plugin/\nbuild.log\n/sub dir/gen.txt\n' > "$consumer/.gitignore"
    printf '# demo skill\n' > "$plugin/skills/demo/SKILL.md"
    printf 'kept\n' > "$plugin/kept.log"
    printf 'noise\n' > "$plugin/build.log"
    printf 'noise\n' > "$plugin/gen.txt"
    printf 'root readme\n' > "$consumer/README.md"
    printf 'test\n' > "$consumer/tests/t.sh"
    cp "$repo_root/plugin-dev/dogfood.sh" "$repo_root/plugin-dev/dist-build.sh" \
        "$repo_root/plugin-dev/dogfood-sync.sh" "$repo_root/plugin-dev/dist.sh" \
        "$repo_root/plugin-dev/plugin-root.sh" "$consumer/plugin-dev/"
    git -C "$consumer" add -A
    git -C "$consumer" -c user.name=fixture -c user.email=fixture@example.invalid \
        -c commit.gpgsign=false commit -q -m fixture
}

# run_sync <setting>: run the vendored script's sync from $sandbox with
# PLUGIN_DEV_PLUGIN_ROOT set to <setting>. Sets $rc, $out and $err.
run_sync() {
    local errfile="$sandbox/stderr"
    set +e
    out="$(cd "$sandbox" && PLUGIN_DEV_PLUGIN_ROOT="$1" \
        bash "$consumer/plugin-dev/dogfood.sh" sync 2>"$errfile")"
    rc=$?
    set -e
    err="$(cat "$errfile")"
}

# copy_files: the files of the copy, sorted, one per line.
copy_files() {
    (cd "$consumer/dist/plugin" && find . -type f | LC_ALL=C sort | sed 's|^\./||')
}

echo "=== sync copies the plugin root's files, not the repo root's ==="
make_consumer
run_sync "sub dir"
assert_eq "$rc" "0" "plugin-root sync exit code"
assert_eq "$out" "" "plugin-root sync prints nothing on stdout"
assert_eq "$(copy_files)" "$(printf '%s\n' .claude-plugin/plugin.json kept.log skills/demo/SKILL.md)" \
    "plugin-root sync: the plugin root's files, the ignored ones left out"
assert_absent "$consumer/dist/plugin/sub dir" "plugin-root sync: no nested plugin root"
run_sync "sub dir/"
assert_eq "$rc" "0" "plugin-root sync, trailing slash, exit code"
assert_file "$consumer/dist/plugin/.claude-plugin/plugin.json" "plugin-root sync, trailing slash"

echo "=== sync with . copies the repo root ==="
make_consumer
mkdir -p "$consumer/.claude-plugin"
printf '{"name":"root","version":"1.0.0"}\n' > "$consumer/.claude-plugin/plugin.json"
run_sync .
assert_eq "$rc" "0" "dot sync exit code"
assert_file "$consumer/dist/plugin/README.md" "dot sync copies the repo root"
assert_file "$consumer/dist/plugin/sub dir/kept.log" "dot sync copies the subdirectory as a subdirectory"

echo "=== sync takes dist.include's paths under the plugin root ==="
make_consumer
printf '%s\n' .claude-plugin skills > "$consumer/dist.include"
run_sync "sub dir"
assert_eq "$rc" "0" "plugin-root allowlist exit code"
assert_eq "$(copy_files)" "$(printf '%s\n' .claude-plugin/plugin.json skills/demo/SKILL.md)" \
    "plugin-root allowlist: only the listed paths of the plugin root"

echo "=== sync syncs a root build's ignored output under the plugin root ==="
make_consumer
printf '%s\n' .claude-plugin skills gen.txt > "$consumer/dist.include"
printf 'build:\n\t@printf built > "sub dir/gen.txt"\n' > "$consumer/justfile"
run_sync "sub dir"
assert_eq "$rc" "0" "plugin-root build exit code"
assert_eq "$(cat "$consumer/dist/plugin/gen.txt" 2>/dev/null || true)" "built" \
    "plugin-root build: the build's ignored output is synced"
assert_eq "$(cat "$plugin/gen.txt")" "noise" "plugin-root build: the worktree is not built in"

echo "=== sync refuses a root naming no manifest, naming the setting ==="
make_consumer
run_sync tests
assert_eq "$rc" "1" "no-manifest root exit code"
assert_eq "$err" "dogfood: PLUGIN_DEV_PLUGIN_ROOT=tests names no directory with a .claude-plugin/plugin.json in $consumer; sync refused" \
    "no-manifest root: one line naming the setting"
assert_absent "$consumer/dist" "no-manifest root: dist/ untouched"

echo "=== sync refuses a listed path only the repo root holds ==="
make_consumer
printf '%s\n' .claude-plugin tests > "$consumer/dist.include"
run_sync "sub dir"
assert_eq "$rc" "1" "root-only path exit code"
assert_eq "$err" "dist: dist.include lists 'tests', which matches nothing in $plugin" \
    "root-only path: refused, naming the plugin root"
assert_absent "$consumer/dist" "root-only path: dist/ untouched"

if [ "$failures" -ne 0 ]; then
    printf '\n%d dogfood sync plugin-root assertion(s) failed\n' "$failures" >&2
    exit 1
fi
echo "dogfood sync plugin-root ok"
