#!/usr/bin/env bash
# Pins plugin-dev/hooks/hooks.json, the hooks the plugin-rig plugin registers.
# Scenarios: the file parses as JSON; it registers exactly the three hooks
# install.sh used to wire, event, matcher and command each (version-guard on
# PreToolUse Write|Edit, dogfood pre-tool on PreToolUse Write|Edit|NotebookEdit,
# dogfood session-start on SessionStart with no matcher); every command quotes
# "${CLAUDE_PLUGIN_ROOT}", since a bare one word-splits on a plugin root with a
# space and the guard fails open; every script a command names is a shipped
# file. Read through jq, never a regex over the JSON.
#
# Usage: bash tests/hooks-json-test.sh   (run from repo root)
set -euo pipefail

unset CDPATH   # else `cd` may echo its target into the $(cd … && pwd) capture below
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

failures=0
passed=()
fail() {
    printf 'FAIL: %s\n' "$1" >&2
    failures=$((failures + 1))
}

hooks=plugin-dev/hooks/hooks.json

echo "=== hooks.json parses ==="
if ! jq -e . "$hooks" >/dev/null 2>&1; then
    fail "$hooks is missing or not valid JSON"
    printf '\n%d hooks-json assertion(s) failed\n' "$failures" >&2
    exit 1
fi
passed+=("parses")

echo "=== hooks.json registers exactly the three hooks ==="
# One line per registered command: event, matcher ("" when absent), type, command.
actual="$(jq -r '
    .hooks | to_entries[] | .key as $event | .value[]
    | (.matcher // "") as $matcher | .hooks[]
    | [$event, $matcher, .type, .command] | @tsv' "$hooks" | sort)"
# shellcheck disable=SC2016  # ${CLAUDE_PLUGIN_ROOT} is Claude Code's to expand, at hook-fire time
expected="$(sort <<'EOF'
PreToolUse	Write|Edit	command	bash "${CLAUDE_PLUGIN_ROOT}/version-guard.sh"
PreToolUse	Write|Edit|NotebookEdit	command	bash "${CLAUDE_PLUGIN_ROOT}/dogfood.sh" pre-tool
SessionStart		command	bash "${CLAUDE_PLUGIN_ROOT}/dogfood.sh" session-start
EOF
)"
if [ "$actual" = "$expected" ]; then
    passed+=("three hooks")
else
    fail "hooks.json does not register exactly the three hooks"
    diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") \
        | sed 's/^/    /' >&2 || true
fi

echo "=== every command quotes \"\${CLAUDE_PLUGIN_ROOT}\" ==="
quote_ok=1
while IFS= read -r -d '' cmd; do
    # shellcheck disable=SC2016  # the literal text the command must carry
    case "$cmd" in
        *'"${CLAUDE_PLUGIN_ROOT}/'*) ;;
        *) fail "command does not quote \"\${CLAUDE_PLUGIN_ROOT}\": $cmd"; quote_ok=0 ;;
    esac
done < <(jq -j '.hooks[][].hooks[].command + "\u0000"' "$hooks")
[ "$quote_ok" -eq 1 ] && passed+=("quoted plugin root")

echo "=== every script a command names is shipped ==="
script_ok=1
while IFS= read -r -d '' cmd; do
    # shellcheck disable=SC2016  # strip the literal prefix, not an expansion
    script="${cmd#*'"${CLAUDE_PLUGIN_ROOT}/'}"
    script="${script%%'"'*}"
    [ -f "plugin-dev/$script" ] || { fail "plugin-dev/$script is not a file"; script_ok=0; }
done < <(jq -j '.hooks[][].hooks[].command + "\u0000"' "$hooks")
[ "$script_ok" -eq 1 ] && passed+=("scripts shipped")

if [ "$failures" -ne 0 ]; then
    printf '\n%d hooks-json assertion(s) failed\n' "$failures" >&2
    exit 1
fi
echo
echo "hooks.json ok: ${passed[*]}"
