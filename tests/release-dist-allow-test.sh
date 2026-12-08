#!/usr/bin/env bash
# End-to-end test of release.sh honouring dist.validate-allow at both
# validations: the pre-flight reads it from HEAD, the build step from the
# release commit, on a resume too where HEAD has moved past it. Origins are
# local bare repos, `gh` is a stub on PATH, and so is `claude`, which logs its
# argv and, given --json, prints a report holding the claude.ai `bin/` warning
# and exits 1, as `claude plugin validate --strict` does for a plugin shipping
# bin/; without --json it prints a human report and exits 1. With CLAUDE_CLEAN
# set it reports nothing and exits 0.
#
# Siblings: release-dist-prepush-test.sh (the build-and-validate step's
# refusals and undo) and dist-validate-allow-test.sh (dist.sh's matching).
#
# Usage: bash tests/release-dist-allow-test.sh   (run from repo root)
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

base_path="$PATH"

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

out=""
rc=0
run_in() {
    # $1=dir, rest=command. Captures stdout+stderr in $out, status in $rc.
    local dir="$1"
    shift
    set +e
    out="$(cd "$dir" && "$@" 2>&1)"
    rc=$?
    set -e
}

git_init() {
    # $1=path. A repo with a deterministic identity and a bare origin.
    git init -q -b main "$1"
    git -C "$1" config user.email test@example.com
    git -C "$1" config user.name "Toolkit Test"
    git -C "$1" config commit.gpgsign false
    git init -q --bare -b main "$1-origin.git"
    git -C "$1" remote add origin "$1-origin.git"
}

new_sandbox() {
    # $1=1 to commit a dist.validate-allow listing bin, else none. Sets
    # $sandbox, $plugin, $origin, $marketplace; exports MARKETPLACE_DIR, PATH,
    # GH_*, CLAUDE_LOG. The plugin ships bin/ and is released at 1.2.3.
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/release-dist-allow.XXXXXX")"
    sandboxes+=("$sandbox")
    plugin="$sandbox/plugin"
    origin="$plugin-origin.git"
    marketplace="$sandbox/marketplace"

    mkdir -p "$sandbox/bin" "$sandbox/releases"
    cat > "$sandbox/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case "$1 $2" in
    "release view")   [ -f "$GH_RELEASES/$3" ] || exit 1 ;;
    "release create") : > "$GH_RELEASES/$3" ;;
    *) printf 'gh stub: unhandled: %s\n' "$*" >&2; exit 127 ;;
esac
STUB
    cat > "$sandbox/bin/claude" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$CLAUDE_LOG"
[ -z "${CLAUDE_CLEAN:-}" ] || exit 0
for a in "$@"; do
    if [ "$a" = --json ]; then
        printf '%s\n' '{"success":false,"manifest":{"errors":[],"warnings":[]},"contents":[{"file":"bin","errors":[],"warnings":[{"path":"bin","message":"claude.ai refuses a plugin with files in its bin/ folder, though Claude Code loads it.","code":null}]}]}'
        exit 1
    fi
done
echo "claude stub: bin: claude.ai refuses a plugin with files in its bin/ folder"
exit 1
STUB
    chmod +x "$sandbox/bin/gh" "$sandbox/bin/claude"
    export GH_LOG="$sandbox/gh.log"
    export GH_RELEASES="$sandbox/releases"
    export CLAUDE_LOG="$sandbox/claude.log"
    unset CLAUDE_CLEAN
    : > "$GH_LOG"
    : > "$CLAUDE_LOG"
    export PATH="$sandbox/bin:$base_path"

    git_init "$plugin"
    mkdir -p "$plugin/.claude-plugin" "$plugin/plugin-dev" "$plugin/skills/demo" "$plugin/bin"
    cat > "$plugin/.claude-plugin/plugin.json" <<'JSON'
{
  "name": "fixture",
  "version": "1.2.3",
  "description": "test fixture",
  "license": "MIT"
}
JSON
    printf 'word %.0s' $(seq 1 45) > "$plugin/README.md"
    printf '\n' >> "$plugin/README.md"
    printf '# demo skill\n' > "$plugin/skills/demo/SKILL.md"
    printf '#!/bin/sh\n' > "$plugin/bin/tool"
    chmod +x "$plugin/bin/tool"
    printf '%s\n' .claude-plugin README.md skills bin > "$plugin/dist.include"
    if [ "$1" = 1 ]; then
        printf '# claude.ai refuses bin/; this plugin is not published there\nbin\n' \
            > "$plugin/dist.validate-allow"
    fi
    cp "$repo_root"/plugin-dev/*.sh "$plugin/plugin-dev/"
    git -C "$plugin" add -A
    git -C "$plugin" commit -qm "init"
    git -C "$plugin" tag -a v1.2.3 -m "Release 1.2.3"
    git -C "$plugin" push -q -u origin main
    git -C "$plugin" push -q origin v1.2.3
    git -C "$plugin" remote set-head origin main

    git_init "$marketplace"
    mkdir -p "$marketplace/.claude-plugin"
    jq -n '{plugins: [{name: "fixture", source: {source: "github", repo: "o/fixture"}, version: "1.2.3"}]}' \
        > "$marketplace/.claude-plugin/marketplace.json"
    git -C "$marketplace" add -A
    git -C "$marketplace" commit -qm "init"
    git -C "$marketplace" push -q -u origin main
    export MARKETPLACE_DIR="$marketplace"
}

origin_sha() {
    # $1=full ref name. Empty when origin lacks it.
    git ls-remote "$origin" "$1" | cut -f1
}

json_calls() {
    grep -c -- '--json' "$CLAUDE_LOG" || true
}

stop_at_main_push() {
    # A release run that makes the commit and tag and stops at the main push.
    cat > "$origin/hooks/pre-receive" <<'HOOK'
#!/bin/sh
while read -r old new ref; do
    [ "$ref" != refs/heads/main ] || exit 1
done
HOOK
    chmod +x "$origin/hooks/pre-receive"
    run_in "$plugin" bash plugin-dev/release.sh patch
    rm -f "$origin/hooks/pre-receive"
    assert_eq "$rc" "1" "$1: the release stopped at the main push"
    assert_eq "$(git -C "$plugin" log -1 --format=%s)" "release: 1.2.4" "$1: the release commit is HEAD"
}

echo "=== without dist.validate-allow the bin warning refuses the release ==="
new_sandbox 0
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "no allow file: exit code"
assert_contains "$out" "claude.ai refuses a plugin" "no allow file: the warning is shown"
assert_eq "$(git -C "$plugin" log -1 --format=%s)" "init" "no allow file: no release commit"
assert_eq "$(json_calls)" "0" "no allow file: plain --strict, no JSON"

echo "=== a committed dist.validate-allow accepts it at both validations ==="
new_sandbox 1
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "allowed: exit code"
assert_contains "$out" "accepts a warning dist.validate-allow lists: bin: claude.ai refuses" \
    "allowed: the release output names the accepted warning"
assert_eq "$(json_calls)" "2" "allowed: the pre-flight and the release commit both read the file"
tip="$(origin_sha refs/heads/dist)"
assert_eq "$(git -C "$origin" ls-tree -r --name-only "$tip" 2>/dev/null | grep -c '^bin/tool$' || true)" "1" \
    "allowed: the dist branch ships bin/"
assert_eq "$(git -C "$origin" ls-tree --name-only "$tip" -- dist.validate-allow 2>/dev/null || true)" "" \
    "allowed: dist.validate-allow is not shipped"

echo "=== a resume reads the release commit's file, not HEAD's: removed after ==="
new_sandbox 1
stop_at_main_push "removed after"
git -C "$plugin" rm -q dist.validate-allow
git -C "$plugin" commit -qm "drop the allow file"
: > "$CLAUDE_LOG"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "removed after: resume exit code"
assert_eq "$(json_calls)" "1" "removed after: the release commit's file was read"
assert_eq "$(git -C "$origin" log -1 --format=%s "$(origin_sha refs/heads/dist)" 2>/dev/null || true)" \
    "dist v1.2.4 from $(git -C "$plugin" rev-parse -q --verify 'v1.2.4^{commit}' || true)" "removed after: dist built from the release commit"

echo "=== a resume reads the release commit's file, not HEAD's: added after ==="
new_sandbox 0
export CLAUDE_CLEAN=1
stop_at_main_push "added after"
unset CLAUDE_CLEAN
printf 'bin\n' > "$plugin/dist.validate-allow"
git -C "$plugin" add dist.validate-allow
git -C "$plugin" commit -qm "add the allow file"
: > "$CLAUDE_LOG"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "1" "added after: resume exit code"
assert_eq "$(json_calls)" "0" "added after: HEAD's file was not read"
assert_contains "$out" "claude.ai refuses a plugin" "added after: the warning is shown"
assert_eq "$(origin_sha refs/heads/dist)" "" "added after: no dist branch on origin"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall release dist allow scenarios passed\n'
