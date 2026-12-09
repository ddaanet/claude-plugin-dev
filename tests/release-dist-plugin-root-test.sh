#!/usr/bin/env bash
# End-to-end test of release.sh publishing the dist branch with
# PLUGIN_DEV_PLUGIN_ROOT naming a subdirectory plugin: dist.include stays at the
# repo root, lists paths under the plugin root, and the dist tree holds the
# plugin root's contents at its own root, validated there; a listed path only
# the repo root holds refuses the release before any commit or tag. No network:
# origins are local bare repos, `gh` and `claude` stubs.
#
# Usage: bash tests/release-dist-plugin-root-test.sh   (run from repo root)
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

assert_not_contains() {
    # $1=haystack $2=needle $3=label
    # Residual bound: the needle is a grep BRE matched line by line --
    # a metacharacter in it is live, and a needle that spans a newline
    # can never match.
    # A here-string, never a pipe: under pipefail grep -q exits on its first
    # match, the writer can take SIGPIPE, and the pipeline reports failure.
    if grep -q -- "$2" <<<"$1"; then
        fail "$3: output contained '$2'"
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

# out/rc from the last run_in call.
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
    # Sets $sandbox, $plugin, $marketplace; exports MARKETPLACE_DIR, PATH, GH_*.
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/release-dist-plugin-root.XXXXXX")"
    sandboxes+=("$sandbox")
    plugin="$sandbox/plugin"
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
    # Logs its argv, then the files of the directory it was pointed at.
    cat > "$sandbox/bin/claude" <<'STUB'
#!/bin/sh
printf 'args: %s\n' "$*" >> "$CLAUDE_LOG"
for a in "$@"; do [ -d "$a" ] && (cd "$a" && find . -type f | sort | sed 's/^/file: /') >> "$CLAUDE_LOG"; done
exit 0
STUB
    chmod +x "$sandbox/bin/gh" "$sandbox/bin/claude"
    export CLAUDE_LOG="$sandbox/claude.log"
    : > "$CLAUDE_LOG"
    export GH_LOG="$sandbox/gh.log"
    export GH_RELEASES="$sandbox/releases"
    : > "$GH_LOG"
    export PATH="$sandbox/bin:$PATH"

    # The plugin lives in sub/; the repo root holds no manifest, and a README
    # and plans/ of its own that must not ship.
    git_init "$plugin"
    mkdir -p "$plugin/sub/.claude-plugin" "$plugin/sub/skills/demo" "$plugin/plugin-dev" "$plugin/plans"
    printf 'word %.0s' $(seq 1 45) > "$plugin/sub/README.md"
    printf '\n' >> "$plugin/sub/README.md"
    printf '# demo skill\n' > "$plugin/sub/skills/demo/SKILL.md"
    printf 'the repo root readme\n' > "$plugin/README.md"
    printf 'a plan, not shipped\n' > "$plugin/plans/x.md"
    printf '%s\n' .claude-plugin README.md skills > "$plugin/dist.include"
    cat > "$plugin/sub/.claude-plugin/plugin.json" <<'JSON'
{
  "name": "fixture",
  "version": "1.2.3",
  "description": "test fixture",
  "license": "MIT"
}
JSON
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

market_version() {
    jq -r '.plugins[] | select(.name=="fixture") | .version' \
        "$marketplace/.claude-plugin/marketplace.json"
}

echo "=== release: the dist tree holds the plugin root's listed contents at its root ==="
new_sandbox
run_in "$plugin" env PLUGIN_DEV_PLUGIN_ROOT=sub bash plugin-dev/release.sh minor
assert_eq "$rc" "0" "plugin-root dist release exit code"
assert_contains "$out" "Release v1.3.0 complete" "plugin-root dist release summary"
dist_files="$(git -C "$plugin-origin.git" ls-tree -r --name-only dist 2>/dev/null | tr '\n' ' ' || true)"
assert_eq "$dist_files" ".claude-plugin/plugin.json README.md skills/demo/SKILL.md " "plugin-root dist branch files"
assert_eq "$(git -C "$plugin-origin.git" show dist:.claude-plugin/plugin.json 2>/dev/null | jq -r .version)" "1.3.0" \
    "plugin-root dist manifest is the bumped one"
assert_eq "$(git -C "$plugin-origin.git" show dist:README.md 2>/dev/null)" "$(cat "$plugin/sub/README.md")" \
    "plugin-root dist README is the plugin root's"
assert_eq "$(git -C "$plugin" ls-remote origin refs/tags/dist-v1.3.0 | wc -l | tr -d ' ')" "1" "plugin-root dist tag pushed"
claude_log="$(cat "$CLAUDE_LOG")"
assert_contains "$claude_log" "file: ./.claude-plugin/plugin.json" "plugin-root validate sees the manifest at the tree's root"
assert_not_contains "$claude_log" "file: ./sub/" "plugin-root validate sees no sub/"

echo "=== release: a listed path only the repo root holds refuses before any commit ==="
new_sandbox
printf '%s\n' .claude-plugin plans > "$plugin/dist.include"
git -C "$plugin" commit -qam "list plans"
git -C "$plugin" push -q origin main
run_in "$plugin" env PLUGIN_DEV_PLUGIN_ROOT=sub bash plugin-dev/release.sh minor
assert_eq "$rc" "1" "plugin-root dist refusal exit code"
assert_contains "$out" "dist.include lists 'plans', which matches nothing" "plugin-root dist refusal names the path"
assert_contains "$out" "nothing was done" "plugin-root dist refusal did nothing"
assert_eq "$(git -C "$plugin" tag --list 'v*')" "v1.2.3" "plugin-root dist refusal creates no tag"
assert_eq "$(git -C "$plugin" log -1 --format=%s)" "list plans" "plugin-root dist refusal makes no commit"

if [ "$failures" -gt 0 ]; then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
echo "all plugin-root dist release checks passed"
