#!/usr/bin/env bash
# End-to-end test of plugin-dev/check-refs.sh with a `build` recipe, against real
# git repos in a temp dir.
#
# Scope: on disk, with a dist.include, a public build recipe and no --shipped,
# the script builds in a scratch copy and judges references against the result:
# a listed path only the build creates exists, the listed paths are read and
# are targets as the build left them (generated, changed or deleted), nothing the
# build does outside them counts, a failing build is refused, the caller's tree and the scratch directory are left as they were,
# and the run holds inside a real pre-commit hook of a repo with a submodule.
# Without a build recipe, or with --shipped, no build runs.
#
# Usage: bash tests/check-refs-build-test.sh   (run from repo root)
set -euo pipefail

# When run as this repo's own pre-commit hook, the enclosing `git commit`
# leaks GIT_DIR/GIT_INDEX_FILE/etc. into this process's environment. Every
# git command below targets a synthetic fixture repo, never this repo.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)

unset CDPATH   # else `cd` may echo its target into a $(cd … && pwd) capture
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
check="$repo_root/plugin-dev/check-refs.sh"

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
    # pipe: under pipefail grep -q can SIGPIPE the writer.
    if ! grep -qF -- "$2" <<<"$1"; then
        fail "$3: output did not contain '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
    fi
}
assert_not_contains() {
    # $1=haystack $2=needle $3=label
    if grep -qF -- "$2" <<<"$1"; then
        fail "$3: output unexpectedly contained '$2'"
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

# mk_plugin <build-body>: a fresh git repo $repo whose own path holds a space,
# one commit, a plugin layout and a justfile whose build recipe has the given
# body, one line per argument. dist.include lists a gen/ directory that does
# not exist until the build makes it. The build also appends a line to $ran, so
# a test can tell a build that ran from one that did not. $scratch is the
# TMPDIR of every run, so a scratch directory left behind shows.
mk_plugin() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/check-refs-build.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    repo="$sandbox/plug in"
    ran="$sandbox/ran"
    scratch="$sandbox/scratch"
    mkdir -p "$repo" "$scratch"
    : > "$ran"
    git -C "$repo" init -q
    git -C "$repo" config user.name t
    git -C "$repo" config user.email t@example.com
    git -C "$repo" config commit.gpgsign false
    put .claude-plugin/plugin.json '{"name":"fixture","version":"1.0.0"}'
    put skills/demo/SKILL.md '# demo'
    put README.md '# fixture' '' '[skill](skills/demo/SKILL.md)'
    put dist.include .claude-plugin skills README.md gen
    put justfile "set quiet" "build:" "    echo ran >> '$ran'" "$@"
    git -C "$repo" add -A
    git -C "$repo" commit -q -m init
}

# put <path> <line...>: write a file under $repo, one argument per line.
put() {
    local f="$repo/$1"
    shift
    mkdir -p "$(dirname "$f")"
    printf '%s\n' "$@" > "$f"
}

# run_check <args...>: run the script with cwd at $repo. Sets $rc, $out, $err.
run_check() {
    rc=0
    (cd "$repo" && TMPDIR="$scratch" bash "$check" "$@" >"$sandbox/stdout" 2>"$sandbox/stderr") || rc=$?
    out="$(cat "$sandbox/stdout")"
    err="$(cat "$sandbox/stderr")"
}

# builds: how many times the build ran.
builds() {
    wc -l < "$ran" | tr -d ' '
}

# expect_clean <label>: no scratch directory is left, and the tree is as the
# commit has it: no generated file, nothing modified or untracked.
expect_clean() {
    assert_eq "$(ls -A "$scratch")" "" "$1: scratch directory removed"
    assert_eq "$(git -C "$repo" status --porcelain)" "" "$1: working tree and index unchanged"
}

echo "=== a listed path only the build creates passes ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md"
run_check
assert_eq "$rc" "0" "built path: exit code"
assert_eq "$err" "" "built path: stderr"
assert_contains "$out" "shipped stays shipped" "built path: the shipped check ran"
assert_eq "$(builds)" "1" "built path: the build ran once"
expect_clean "built path"

echo "=== a link to a generated shipped file passes ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md"
put README.md '# fixture' '' '[gen](gen/out.md)'
git -C "$repo" commit -q -am link
run_check
assert_eq "$rc" "0" "link to generated: exit code"
assert_eq "$err" "" "link to generated: stderr"
assert_contains "$out" "1 references from" "link to generated: the reference was counted"

echo "=== a link to a generated unlisted file is refused ==="
mk_plugin "    mkdir -p gen out" "    printf '# gen\\n' > gen/out.md" "    printf '# out\\n' > out/x.md"
put README.md '# fixture' '' '[x](out/x.md)'
git -C "$repo" commit -q -am link
run_check
assert_eq "$rc" "1" "link to unlisted generated: exit code"
assert_eq "$out" "" "link to unlisted generated: stdout"
assert_contains "$err" "README.md:3: out/x.md — does not exist" "link to unlisted generated: named"

echo "=== a broken link inside a generated file is refused, naming it ==="
mk_plugin "    mkdir -p gen" "    printf '[gone](nope.md)\\n' > gen/bad.md"
run_check
assert_eq "$rc" "1" "broken generated: exit code"
assert_eq "$out" "" "broken generated: stdout"
assert_contains "$err" "gen/bad.md:1: nope.md — does not exist" "broken generated: named by its path in the plugin"
assert_not_contains "$err" "$scratch" "broken generated: the scratch path is never named"
expect_clean "broken generated"

echo "=== a generated Markdown file outside a listed path is not read ==="
mk_plugin "    mkdir -p gen out" "    printf '# gen\\n' > gen/out.md" "    printf '[gone](nope.md)\\n' > out/bad.md"
run_check
assert_eq "$rc" "0" "unlisted generated file: exit code"
assert_eq "$err" "" "unlisted generated file: stderr"

echo "=== a placeholder link the build fills in, in a committed listed file, passes ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" \
    "    sed 's|@GEN@|gen|' README.md > README.new" "    mv README.new README.md"
put README.md '# fixture' '' '[gen](@GEN@/out.md)'
git -C "$repo" commit -q -am placeholder
run_check
assert_eq "$rc" "0" "filled placeholder: exit code"
assert_eq "$err" "" "filled placeholder: stderr"
assert_contains "$out" "1 references from" "filled placeholder: the reference was counted once"
expect_clean "filled placeholder"

echo "=== a link the build breaks in a committed listed file is refused ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" "    printf '[gone](nope.md)\\n' >> skills/demo/SKILL.md"
run_check
assert_eq "$rc" "1" "broken by the build: exit code"
assert_eq "$err" "skills/demo/SKILL.md:2: nope.md — does not exist" "broken by the build: the one line, by its path in the plugin"
expect_clean "broken by the build"

echo "=== a listed file the build deletes is no longer a target ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" "    rm skills/old.md"
put skills/old.md '[gone](nope.md)'
put README.md '# fixture' '' '[old](skills/old.md)'
git -C "$repo" add -A
git -C "$repo" commit -q -m old
run_check
assert_eq "$rc" "1" "deleted by the build: exit code"
assert_eq "$err" "README.md:3: skills/old.md — does not exist" "deleted by the build: the link is refused, the file not read"

echo "=== a committed generated file removed with rm and rebuilt passes ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md"
put gen/out.md '# gen'
put README.md '# fixture' '' '[gen](gen/out.md)'
git -C "$repo" add -A
git -C "$repo" commit -q -m generated
rm "$repo/gen/out.md"
run_check
assert_eq "$rc" "0" "removed and rebuilt: exit code"
assert_eq "$err" "" "removed and rebuilt: stderr"

echo "=== what the build does to unlisted files does not count ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" \
    "    printf '[gone](nope.md)\\n' >> notes/a.md" "    rm notes/b.md"
put notes/a.md '[b](b.md)'
put notes/b.md '# b'
git -C "$repo" add -A
git -C "$repo" commit -q -m notes
run_check
assert_eq "$rc" "0" "unlisted files changed: exit code"
assert_eq "$err" "" "unlisted files changed: stderr"
put notes/a.md '[gone](nope.md)'
put justfile "set quiet" "build:" "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" "    printf '# a\\n' > notes/a.md"
run_check
assert_eq "$rc" "1" "unlisted file repaired by the build: exit code"
assert_eq "$err" "notes/a.md:1: nope.md — does not exist" "unlisted file repaired by the build: still refused"

echo "=== a failing build is refused ==="
mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md" "    exit 7"
run_check
assert_eq "$rc" "1" "failing build: exit code"
assert_eq "$out" "" "failing build: stdout"
assert_contains "$err" "check-refs: the build (just build) failed with status 7" "failing build: named, with its prefix"
expect_clean "failing build"

echo "=== a justfile without a build recipe, and a private one, run nothing ==="
mk_plugin "    mkdir -p gen"
put justfile "[private]" "build:" "    echo ran >> '$ran'" "    mkdir -p gen"
put gen/out.md '# gen'
git -C "$repo" add -A
git -C "$repo" commit -q -m private
run_check
assert_eq "$rc" "0" "private build: exit code"
assert_eq "$(builds)" "0" "private build: nothing ran"
put justfile "precommit:" "    echo ok"
run_check
assert_eq "$rc" "0" "no build: exit code"
assert_eq "$(builds)" "0" "no build: nothing ran"

echo "=== --shipped runs no build ==="
mk_plugin "    mkdir -p gen"
run_check --shipped skills README.md
assert_eq "$rc" "0" "--shipped: exit code"
assert_eq "$(builds)" "0" "--shipped: nothing ran"

echo "=== a plugin with no dist.include runs no build ==="
mk_plugin "    mkdir -p gen"
git -C "$repo" rm -q -f dist.include
run_check
assert_eq "$rc" "0" "no dist.include: exit code"
assert_eq "$(builds)" "0" "no dist.include: nothing ran"

# mk_hooked: mk_plugin whose build makes gen/, a submodule at vendor/sub, and
# a pre-commit hook that runs the script, as precommit does.
mk_hooked() {
    mk_plugin "    mkdir -p gen" "    printf '# gen\\n' > gen/out.md"
    mkdir -p "$sandbox/sub"
    git -C "$sandbox/sub" init -q
    git -C "$sandbox/sub" config user.name t
    git -C "$sandbox/sub" config user.email t@example.com
    printf '# sub\n' > "$sandbox/sub/README.md"
    git -C "$sandbox/sub" add -A
    git -C "$sandbox/sub" commit -q -m sub
    git -C "$repo" -c protocol.file.allow=always submodule add -q "$sandbox/sub" vendor/sub
    git -C "$repo" commit -q -m submodule
    printf '#!/bin/sh\nTMPDIR=%s exec bash %s\n' "'$scratch'" "'$check'" > "$repo/.git/hooks/pre-commit"
    chmod +x "$repo/.git/hooks/pre-commit"
}

# commit_run <args...>: git commit with the args, in $repo. Sets $rc, $err.
commit_run() {
    rc=0
    git -C "$repo" commit -q "$@" >"$sandbox/stdout" 2>"$sandbox/stderr" || rc=$?
    err="$(cat "$sandbox/stderr")"
}

echo "=== a pre-commit hook, git commit, with a submodule ==="
mk_hooked
put README.md '# fixture' '' '[gen](gen/out.md)'
git -C "$repo" add README.md
commit_run -m staged
assert_eq "$rc" "0" "git commit in a hook: exit code"
assert_eq "$(builds)" "1" "git commit in a hook: the build ran"
assert_eq "$(git -C "$repo" show HEAD:README.md | tail -1)" "[gen](gen/out.md)" "git commit in a hook: the commit landed"
assert_eq "$(ls -A "$scratch")" "" "git commit in a hook: scratch directory removed"

echo "=== a pre-commit hook, git commit -a, with a submodule ==="
mk_hooked
put README.md '# fixture' '' '[gen](gen/out.md)'
commit_run -a -m all
assert_eq "$rc" "0" "git commit -a in a hook: exit code"
assert_eq "$(builds)" "1" "git commit -a in a hook: the build ran"
assert_eq "$(git -C "$repo" show HEAD:README.md | tail -1)" "[gen](gen/out.md)" "git commit -a in a hook: the commit landed"
assert_eq "$(ls -A "$scratch")" "" "git commit -a in a hook: scratch directory removed"

echo "=== a pre-commit hook refuses a broken generated link ==="
mk_hooked
put justfile "build:" "    mkdir -p gen" "    printf '[gone](nope.md)\\n' > gen/bad.md"
commit_run -a -m broken
assert_eq "$rc" "1" "hook, broken generated link: exit code"
assert_contains "$err" "gen/bad.md:1: nope.md — does not exist" "hook, broken generated link: named"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall check-refs build scenarios passed\n'
