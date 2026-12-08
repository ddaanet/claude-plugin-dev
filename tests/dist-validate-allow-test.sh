#!/usr/bin/env bash
# End-to-end test of plugin-dev/dist.sh's validate subcommand given a source
# commit, against real git repos in a temp dir: a dist.validate-allow file in
# that commit lists the warning paths `claude plugin validate --strict` may
# report and still pass. `claude` is a stub on PATH that logs its argv, prints
# the JSON report in $CLAUDE_STUB_REPORT when given --json and a human report
# otherwise, and exits $CLAUDE_STUB_RC.
#
# Scope: dist.sh validate <tree> <commit>. Its sibling dist-subcommands-test.sh
# covers validate without a commit, which must not change.
#
# Usage: bash tests/dist-validate-allow-test.sh   (run from repo root)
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

bin_msg="claude.ai refuses a plugin with files in its bin/ folder, though Claude Code loads it."
author_msg="No author information provided."

# mk_repo: a fresh sandbox with a plugin repo $repo whose path contains a
# space, shipping a bin/ tool, plus the claude stub in $sandbox/stubbin. No
# commit yet, no dist.validate-allow.
mk_repo() {
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dist-validate-allow.XXXXXX")" || exit 1
    sandbox="$(cd "$sandbox" && pwd -P)"
    sandboxes+=("$sandbox")
    repo="$sandbox/plug in"
    stub_rc=0
    mkdir -p "$repo/.claude-plugin" "$repo/skills/demo" "$repo/bin" "$sandbox/stubbin"
    git -C "$repo" init -q
    printf '{"name":"fixture","version":"1.0.0","license":"MIT"}\n' > "$repo/.claude-plugin/plugin.json"
    printf 'word %.0s' $(seq 1 50) > "$repo/README.md"
    printf '# demo skill\n' > "$repo/skills/demo/SKILL.md"
    printf '#!/bin/sh\n' > "$repo/bin/tool"
    chmod +x "$repo/bin/tool"
    printf '%s\n' .claude-plugin skills bin README.md > "$repo/dist.include"
    cat > "$sandbox/stubbin/claude" <<'STUB'
#!/bin/sh
echo "--- call $*" >> "$CLAUDE_STUB_LOG"
json=0
for a in "$@"; do [ "$a" = --json ] && json=1; done
if [ "$json" = 1 ]; then
    cat "$CLAUDE_STUB_REPORT"
else
    echo "stub human report"
fi
exit "${CLAUDE_STUB_RC:-0}"
STUB
    chmod +x "$sandbox/stubbin/claude"
    report '[]' '[]' '[]'
}

# report <manifest-warnings> <contents-warnings> <contents-errors>: the JSON
# report the stub prints, shaped as claude's: warnings and errors under
# .manifest and under each .contents[] entry, each {path, message, code}.
report() {
    jq -n --argjson mw "$1" --argjson cw "$2" --argjson ce "$3" '{
        success: false, strict: true, target: "x",
        manifest: {file: "x", type: "plugin", errors: [], warnings: $mw},
        contents: [{file: "bin", type: "plugin", errors: $ce, warnings: $cw}],
        directory: {findings: [{code: "ICON_MISSING", severity: "warning", message: "no icon"}]}
    }' > "$sandbox/report.json"
}

# warning <path> <message>: one warning object.
warning() {
    jq -cn --arg p "$1" --arg m "$2" '{path: $p, message: $m, code: null}'
}

# set_allow <lines...>: write dist.validate-allow, one argument per line.
set_allow() {
    printf '%s\n' "$@" > "$repo/dist.validate-allow"
}

# commit_fixture: commit everything in $repo; sets $src and $tree, the dist
# tree built from it.
commit_fixture() {
    git -C "$repo" add -A
    git -C "$repo" -c user.name=t -c user.email=t@example.invalid \
        -c commit.gpgsign=false commit -q -m fixture
    src="$(git -C "$repo" rev-parse HEAD)"
    run_dist tree "$src"
    tree="$out"
    : > "$sandbox/claude.log"
}

# run_dist <args...>: run the script with cwd at $repo and the stub claude on
# PATH (or $run_path instead of PATH). Sets $rc, $out and $err.
run_dist() {
    rc=0
    (cd "$repo" && PATH="${run_path:-$sandbox/stubbin:$PATH}" \
        CLAUDE_STUB_LOG="$sandbox/claude.log" CLAUDE_STUB_RC="$stub_rc" \
        CLAUDE_STUB_REPORT="$sandbox/report.json" \
        "$bash_path" "$dist" "$@" >"$sandbox/stdout" 2>"$sandbox/stderr") || rc=$?
    out="$(cat "$sandbox/stdout")"
    err="$(cat "$sandbox/stderr")"
}
bash_path="$(type -P bash)"

claude_log() {
    cat "$sandbox/claude.log" 2>/dev/null || true
}

echo "=== an allowed bin warning passes, and says so on stderr ==="
mk_repo
set_allow '# claude.ai refuses bin/; this plugin is not published there' '' bin
commit_fixture
report '[]' "[$(warning bin "$bin_msg")]" '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "0" "allowed: exit code"
assert_eq "$out" "" "allowed: stdout is empty"
assert_contains "$err" "bin: $bin_msg" "allowed: stderr names the accepted warning"
assert_contains "$(claude_log)" "--- call plugin validate --strict --json" "allowed: claude ran with --strict --json"

echo "=== a warning the file does not list fails, with the human report ==="
mk_repo
set_allow bin
commit_fixture
report "[$(warning author "$author_msg")]" "[$(warning bin "$bin_msg")]" '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "unlisted: exit code"
assert_eq "$out" "" "unlisted: stdout is empty"
assert_contains "$err" "stub human report" "unlisted: the human report is on stderr"
assert_contains "$err" "'author'" "unlisted: stderr names the unaccepted warning"
assert_not_contains "$err" "'bin'" "unlisted: the accepted warning is not named as unaccepted"
calls="$(claude_log)"
assert_contains "$calls" "--- call plugin validate --strict --json" "unlisted: the JSON run"
assert_eq "$(grep -c -- '--- call plugin validate --strict /' <<<"$calls" || true)" "1" \
    "unlisted: one human run, --strict and no --json"

echo "=== an error fails even when every warning is allowed ==="
mk_repo
set_allow bin
commit_fixture
report '[]' "[$(warning bin "$bin_msg")]" "[$(warning bin "bin/tool is broken")]"
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "error: exit code"
assert_eq "$out" "" "error: stdout is empty"
assert_contains "$err" "stub human report" "error: the human report is on stderr"
assert_contains "$err" "reported 1 error(s)" "error: stderr says an error was reported"

echo "=== a failure with no warning and no error is not accepted ==="
mk_repo
set_allow bin
commit_fixture
report '[]' '[]' '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "nothing reported: exit code"
assert_contains "$err" "stub human report" "nothing reported: the human report is on stderr"
assert_contains "$err" "dist: claude plugin validate failed with no warning for dist.validate-allow to accept" "nothing reported: names the problem"

echo "=== a report that is not JSON is not accepted ==="
printf 'not json\n' > "$sandbox/report.json"
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "not JSON: exit code"
assert_eq "$out" "" "not JSON: stdout is empty"
assert_contains "$err" "dist: claude plugin validate --json gave no report jq could read" "not JSON: names the problem"

echo "=== an empty report is not accepted ==="
# jq reads an empty file as no input: it prints nothing and exits 0.
: > "$sandbox/report.json"
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "empty report: exit code"
assert_contains "$err" "dist: claude plugin validate --json gave no report jq could read" "empty report: names the problem"
assert_not_contains "$err" "integer expression expected" "empty report: no bash test error"

echo "=== an entry matching no warning passes, named as stale ==="
# A later Claude Code may drop or rename a warning's path: the leftover entry
# must not block a release, only be named so it gets removed.
mk_repo
set_allow bin
commit_fixture
report '[]' '[]' '[]'
stub_rc=0
run_dist validate "$tree" "$src"
assert_eq "$rc" "0" "clean: exit code"
assert_eq "$out" "" "clean: stdout is empty"
assert_contains "$err" "dist.validate-allow lists 'bin', which matches no warning" "clean: the stale entry is named"
assert_eq "$(wc -l <<<"$err" | tr -d ' ')" "1" "clean: one line, the stale entry's"

mk_repo
set_allow bin gone
commit_fixture
report '[]' "[$(warning bin "$bin_msg")]" '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "0" "stale beside a match: exit code"
assert_contains "$err" "lists 'gone', which matches no warning" "stale beside a match: names the stale entry"
assert_not_contains "$err" "lists 'bin'" "stale beside a match: the matched entry is not stale"

echo "=== the file is read from the commit given, not the working tree ==="
mk_repo
commit_fixture
set_allow bin
report '[]' "[$(warning bin "$bin_msg")]" '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "on disk only: exit code"
calls="$(claude_log)"
assert_not_contains "$calls" "--json" "on disk only: the plain --strict run, no JSON"
assert_contains "$err" "stub human report" "on disk only: the human report is on stderr"
assert_eq "$out" "" "on disk only: stdout is empty"

mk_repo
set_allow bin
commit_fixture
rm "$repo/dist.validate-allow"
report '[]' "[$(warning bin "$bin_msg")]" '[]'
stub_rc=1
run_dist validate "$tree" "$src"
assert_eq "$rc" "0" "in the commit, gone from disk: exit code"

echo "=== without a commit the file is not read ==="
: > "$sandbox/claude.log"
run_dist validate "$tree"
assert_eq "$rc" "1" "no commit: exit code"
assert_not_contains "$(claude_log)" "--json" "no commit: the plain --strict run, no JSON"

echo "=== a CRLF allow file is refused ==="
mk_repo
printf 'bin\r\n' > "$repo/dist.validate-allow"
commit_fixture
stub_rc=0
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "CRLF: exit code"
assert_contains "$err" "dist.validate-allow has CRLF" "CRLF: names the file"
assert_eq "$(claude_log)" "" "CRLF: claude not called"

echo "=== an entry with a trailing blank is refused ==="
mk_repo
set_allow 'bin '
commit_fixture
run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "blank: exit code"
assert_contains "$err" "dist.validate-allow line 1" "blank: names the file and line"

echo "=== a commit that is not a commit is refused ==="
run_dist validate "$tree" "not-a-commit"
assert_eq "$rc" "1" "bad commit: exit code"
assert_contains "$err" "'not-a-commit' is not a commit" "bad commit: names it"

echo "=== an allow file without jq on PATH refuses ==="
mk_repo
set_allow bin
commit_fixture
nobin="$sandbox/nobin"
mkdir -p "$nobin"
ln -s "$sandbox/stubbin/claude" "$nobin/claude"
for t in git bash sh env mktemp tar sed awk grep cat tr wc sort cut head tail rm mkdir \
    dirname basename find xargs od ls cp mv date uniq tee readlink realpath chmod \
    ln cmp stat expr gzip; do
    p="$(type -P "$t" 2>/dev/null || true)"
    if [[ -n "$p" ]]; then ln -s "$p" "$nobin/$t"; fi
done
assert_eq "$(PATH="$nobin" type -P jq 2>/dev/null || true)" "" "fixture: no jq reachable on the stripped PATH"
run_path="$nobin" run_dist validate "$tree" "$src"
assert_eq "$rc" "1" "no jq: exit code"
assert_contains "$err" "jq" "no jq: names jq"
assert_eq "$(claude_log)" "" "no jq: claude not called"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall dist validate-allow scenarios passed\n'
