#!/usr/bin/env bash
# End-to-end test of plugin-dev/dogfood.sh pre-tool and session-start in a
# consumer whose plugin lives in a subdirectory: the root justfile's
# PLUGIN_DEV_PLUGIN_ROOT, evaluated by just, moves the manifest gate and the
# source path under that directory. The hook's own environment is never read,
# and the justfile is parsed, never evaluated.
# Without the definition the hooks keep the root layout and stay silent here.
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

# set_justfile <line>: the consumer's root justfile holds <line>, or is removed
# when <line> is empty.
set_justfile() {
    if [[ -z "$1" ]]; then
        rm -f "$consumer/justfile"
    else
        printf '%s\n' "$1" > "$consumer/justfile"
    fi
}

# run_hook <mode> [<env-setting> [<path>]]: run the mode against the justfile as
# set. A non-empty <env-setting> also exports PLUGIN_DEV_PLUGIN_ROOT to the hook;
# a non-empty <path> replaces PATH, and its bash runs the script. A pre-tool run
# edits the copy's skill. Sets $rc and $out.
run_hook() {
    local payload env=() sh=bash
    payload="$(jq -cn --arg p "$consumer/dist/plugin/skills/demo/SKILL.md" \
        '{tool_name:"Edit",tool_input:{file_path:$p}}')"
    [[ -z "${2:-}" ]] || env=(PLUGIN_DEV_PLUGIN_ROOT="$2")
    [[ -z "${3:-}" ]] || { env+=(PATH="$3"); sh="$3/bash"; }
    set +e
    out="$(cd "$sandbox/elsewhere" && env ${env[@]+"${env[@]}"} CLAUDE_PROJECT_DIR="$consumer" \
        "$sh" "$sandbox/cache/plugin-rig/dogfood.sh" "$1" <<<"$payload" 2>&1)"
    rc=$?
    set -e
}

set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev"'
run_hook pre-tool
assert_eq "$rc" 0 "pre-tool, subdirectory: exit status"
assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" deny \
    "pre-tool, subdirectory: the edit into the copy is denied"
assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" \
    "is $consumer/plugin-dev/skills/demo/SKILL.md." "pre-tool, subdirectory: the source path"

set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev/"'
run_hook pre-tool
assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" deny \
    "pre-tool, trailing slash: the edit into the copy is denied"

# The justfile is the one source: an environment value alone, or one that
# disagrees with it, changes nothing.
set_justfile ""
run_hook pre-tool plugin-dev
assert_eq "$rc" 0 "pre-tool, no justfile: exit status"
assert_eq "$out" "" "pre-tool, no justfile, variable in the environment: silent"

set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "nowhere"'
run_hook pre-tool plugin-dev
assert_eq "$out" "" "pre-tool, justfile names no manifest, environment disagrees: silent"

# A value that is computed is not read: it is never evaluated either.
set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := `touch "'"$sandbox"'/ran"; echo plugin-dev`'
run_hook pre-tool
assert_eq "$out" "" "pre-tool, backtick value: read as unset, silent"
[[ ! -e "$sandbox/ran" ]] || fail "pre-tool, backtick value: the justfile was evaluated"

set_justfile 'default:'
run_hook pre-tool
assert_eq "$out" "" "pre-tool, justfile without the variable: silent"

set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev"'
run_hook session-start
assert_eq "$rc" 0 "session-start, subdirectory: exit status"
assert_contains "$out" "this session does not load $consumer/dist/plugin" \
    "session-start, subdirectory, copy present: the warning fires"
rm -rf "$consumer/dist/plugin"
run_hook session-start
assert_contains "$out" "no copy at $consumer/dist/plugin, so this session does not load it" \
    "session-start, subdirectory, no copy: the message"

set_justfile ""
run_hook session-start plugin-dev
assert_eq "$out" "" "session-start, no justfile: silent"

set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "nowhere"'
run_hook session-start
assert_eq "$rc" 0 "session-start, justfile names no manifest: exit status"
assert_contains "$(jq -r .systemMessage <<<"$out")" \
    "PLUGIN_DEV_PLUGIN_ROOT names $consumer/nowhere, which holds no .claude-plugin/plugin.json" \
    "session-start, justfile names no manifest: the human is told"

# Without jq the subdirectory cannot be read: a consumer (dist.include in its
# root) is told, any other project stays silent. A PATH of symlinks to every
# tool the hook needs but jq stands in for a machine without it.
nojq="$sandbox/nojq"
mkdir -p "$nojq"
for tool in bash dirname just git cat; do ln -sf "$(command -v "$tool")" "$nojq/$tool"; done
set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev"'
run_nojq() {
    run_hook session-start "" "$nojq"
}
run_nojq
assert_eq "$out" "" "session-start, no jq, no dist.include: silent"
: > "$consumer/dist.include"
run_nojq
assert_contains "$out" "just or jq is not on PATH" "session-start, no jq, dist.include present: the human is told"
rm -f "$consumer/dist.include"

# A control character in the value never reaches the human's terminal.
set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := "no\u{1b}[31mwhere"'
run_hook session-start
assert_contains "$(jq -r .systemMessage <<<"$out")" "names $consumer/no?[31mwhere," \
    "session-start, escape in the value: masked"

# Only the project's own justfile is read: a parent's definition is ignored.
set_justfile ""
printf 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev"\n' > "$sandbox/justfile"
run_hook session-start
assert_eq "$out" "" "session-start, only a parent justfile defines the variable: silent"
rm -f "$sandbox/justfile"

# The justfile is found as just finds it: justfile or .justfile, any letter case.
# A case-folded filesystem cannot hold the spelling apart from justfile, so a
# spelling that lands on the lowercase name is skipped.
set_justfile ""
for name in Justfile .justfile; do
    printf 'export PLUGIN_DEV_PLUGIN_ROOT := "plugin-dev"\n' > "$consumer/$name"
    if [[ "$name" == Justfile && -e "$consumer/justfile" ]]; then
        rm -f "$consumer/$name"
        continue
    fi
    run_hook pre-tool
    assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" deny \
        "pre-tool, $name: the edit into the copy is denied"
    mkdir -p "$consumer/dist/plugin/skills/demo"
    run_hook session-start
    assert_contains "$out" "this session does not load $consumer/dist/plugin" \
        "session-start, $name: the warning fires"
    rm -f "$consumer/$name"
done
rm -rf "$consumer/dist/plugin"

# A consumer (dist.include in its root) whose plugin directory cannot be read
# from the justfile as a plain string is told, whatever the cause.
: > "$consumer/dist.include"
want="the plugin directory could not be read from the justfile as a plain string"
set_justfile ""
run_hook session-start
assert_eq "$rc" 0 "session-start, consumer, no justfile: exit status"
assert_contains "$(jq -r .systemMessage <<<"$out")" "$want" "session-start, consumer, no justfile: the human is told"
assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "$want" \
    "session-start, consumer, no justfile: the agent is told"
set_justfile 'export PLUGIN_DEV_PLUGIN_ROOT := env("X", "plugin-dev")'
run_hook session-start
assert_contains "$(jq -r .systemMessage <<<"$out")" "$want" "session-start, consumer, computed value: the human is told"
set_justfile 'this is not a justfile ::='
run_hook session-start
assert_contains "$(jq -r .systemMessage <<<"$out")" "$want" "session-start, consumer, unparsable justfile: the human is told"
rm -f "$consumer/dist.include"
run_hook session-start
assert_eq "$out" "" "session-start, no dist.include, computed or unparsable justfile: silent"

# A repo-shaped consumer, manifest at the root, stays silent.
mkdir -p "$consumer/.claude-plugin"
printf '{"name":"fixture","version":"1.0.0"}\n' > "$consumer/.claude-plugin/plugin.json"
: > "$consumer/dist.include"
set_justfile 'default:'
mkdir -p "$consumer/dist/plugin"
CLAUDE_CODE_PLUGIN_DIRS="$consumer/dist/plugin" run_hook session-start
assert_eq "$out" "" "session-start, consumer, manifest at the root, copy loaded: silent"
rm -rf "$consumer/.claude-plugin" "$consumer/dist.include" "$consumer/dist/plugin"

if [[ $failures -ne 0 ]]; then
    printf '%d failure(s)\n' "$failures" >&2
    exit 1
fi
echo "dogfood-hooks-plugin-root: pre-tool deny and source path, session-start warning, and silence without the justfile definition under a subdirectory plugin: ok"
