#!/usr/bin/env bash
# End-to-end test of plugin-dev/dogfood.sh pre-tool and session-start in a
# consumer whose plugin lives in a subdirectory: PLUGIN_DEV_PLUGIN_ROOT, read
# from the hook's environment, moves the manifest gate and the source path under
# that directory; unset, the hooks keep the root layout and stay silent here.
#
# Usage: bash tests/dogfood-hooks-plugin-root-test.sh   (run from repo root)
set -euo pipefail

# The enclosing `git commit` leaks GIT_DIR and friends; every git command below
# targets the fixture via `-C`, so dropping them is safe.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)

unset CDPATH # else `cd` may echo its target into a $(cd … && pwd) capture
unset CLAUDE_CODE_PLUGIN_DIRS PLUGIN_DEV_PLUGIN_ROOT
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
    # $1=haystack $2=needle $3=label : a fixed string, matched whole
    if [[ "$1" != *"$2"* ]]; then
        fail "$3: output did not contain '$2'"
        printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
    fi
}

sandbox="$(mktemp -d "${TMPDIR:-/tmp}/dogfood-hooks-plugin-root.XXXXXX")"
sandbox="$(cd "$sandbox" && pwd -P)"
trap 'rm -rf "$sandbox"' EXIT

# The fixture: a git repo whose plugin is plugin-dev/, a synced copy in
# dist/plugin, and the hook script run from outside it, as Claude Code runs a
# plugin's hook from its cache.
consumer="$sandbox/my consumer"
mkdir -p "$consumer/plugin-dev/.claude-plugin" "$consumer/plugin-dev/skills/demo" \
    "$consumer/dist/plugin/skills/demo" "$sandbox/cache/plugin-rig" "$sandbox/elsewhere"
git -C "$consumer" init -q
printf '{"name":"fixture","version":"1.0.0"}\n' > "$consumer/plugin-dev/.claude-plugin/plugin.json"
printf '# demo skill\n' > "$consumer/plugin-dev/skills/demo/SKILL.md"
printf '# demo skill\n' > "$consumer/dist/plugin/skills/demo/SKILL.md"
printf '/dist/plugin/\n' > "$consumer/.gitignore"
cp "$repo_root/plugin-dev/dogfood.sh" "$repo_root/plugin-dev/plugin-root.sh" "$sandbox/cache/plugin-rig/"

# run_hook <mode> <root-setting>: run the mode with PLUGIN_DEV_PLUGIN_ROOT set to
# <root-setting>, or unset when it is empty. A pre-tool run edits the copy's
# skill. Sets $rc and $out.
run_hook() {
    local payload env=()
    payload="$(jq -cn --arg p "$consumer/dist/plugin/skills/demo/SKILL.md" \
        '{tool_name:"Edit",tool_input:{file_path:$p}}')"
    [[ -z "$2" ]] || env=(PLUGIN_DEV_PLUGIN_ROOT="$2")
    set +e
    out="$(cd "$sandbox/elsewhere" && env ${env[@]+"${env[@]}"} CLAUDE_PROJECT_DIR="$consumer" \
        bash "$sandbox/cache/plugin-rig/dogfood.sh" "$1" <<<"$payload" 2>&1)"
    rc=$?
    set -e
}

run_hook pre-tool plugin-dev
assert_eq "$rc" 0 "pre-tool, subdirectory: exit status"
assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" deny \
    "pre-tool, subdirectory: the edit into the copy is denied"
assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" \
    "is $consumer/plugin-dev/skills/demo/SKILL.md." "pre-tool, subdirectory: the source path"

run_hook pre-tool "plugin-dev/"
assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" deny \
    "pre-tool, trailing slash: the edit into the copy is denied"

run_hook pre-tool ""
assert_eq "$rc" 0 "pre-tool, variable unset: exit status"
assert_eq "$out" "" "pre-tool, variable unset: silent, no root manifest"

run_hook session-start plugin-dev
assert_eq "$rc" 0 "session-start, subdirectory: exit status"
assert_contains "$out" "this session does not load $consumer/dist/plugin" \
    "session-start, subdirectory, copy present: the warning fires"
rm -rf "$consumer/dist/plugin"
run_hook session-start plugin-dev
assert_contains "$out" "no copy at $consumer/dist/plugin, so this session does not load it" \
    "session-start, subdirectory, no copy: the message"

run_hook session-start ""
assert_eq "$out" "" "session-start, variable unset: silent, no root manifest"

if [[ $failures -ne 0 ]]; then
    printf '%d failure(s)\n' "$failures" >&2
    exit 1
fi
echo "dogfood-hooks-plugin-root: pre-tool deny and source path, session-start warning, and unset silence under a subdirectory plugin: ok"
