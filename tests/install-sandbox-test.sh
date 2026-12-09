#!/usr/bin/env bash
# End-to-end tests of install.sh's sandbox wiring: it adds "./plugin-dev" to
# .sandbox.filesystem.denyWrite of .claude/settings.json, in the same pipeline
# as the hooks, so a sandboxed Bash call cannot rewrite the vendored hook
# scripts. Against real git repos in a temp dir; no network: the toolkit and its
# "memory" submodule are local bare repos.
#
# Scope: the entry on a fresh file, beside other sandbox keys and denyWrite
# paths, left alone once present, and its line in the report; and the next steps
# the report ends with: the setup steps on a run that vendored the toolkit, and
# on any other run that changed something a commit of the files it wrote and a
# pointer to the manual. Vendoring and the hook wiring are
# install-vendor-test.sh and install-settings-test.sh.
#
# Usage: bash tests/install-sandbox-test.sh   (run from repo root)
set -euo pipefail

# See release-core-test.sh's identical comment: an enclosing `git commit` leaks
# GIT_DIR/GIT_INDEX_FILE/etc. into this process. Every git command below
# targets a synthetic fixture repo via `-C`, never this repo, so it's always
# safe to drop them here.
# shellcheck disable=SC2046  # word-splitting is the point: a var-name list
unset $(git rev-parse --local-env-vars)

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
    # $1=haystack $2=needle $3=label; the needle as in assert_contains.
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

# Recursive submodule transports (add/subtree's on-demand submodule fetch)
# default protocol.file.allow to "user", which local bare-repo fixtures still
# trip on. Every git call below targets local paths only, so allow it broadly
# instead of threading `-c` through each call site.
allow_file() {
    env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always "$@"
}

git_id() {
    git -C "$1" config user.email test@example.com
    git -C "$1" config user.name "Toolkit Test"
    git -C "$1" config commit.gpgsign false
}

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

# Advances the fixture toolkit repo (shaped like this repo: a `memory`
# submodule mounted at top level, consumer-facing files under plugin-dev/) by one
# commit and cuts both tags a real toolkit release cuts.
make_toolkit_release() {
    local toolkit="$1" tag="$2" version="$3" dist_sha
    mkdir -p "$toolkit/plugin-dev"
    mkdir -p "$toolkit/plugin-dev/.claude-plugin"
    printf '{"name": "plugin-rig", "version": "%s"}\n' "$version" > "$toolkit/plugin-dev/.claude-plugin/plugin.json"
    git -C "$toolkit" add -A
    git -C "$toolkit" commit -qm "toolkit: $version"
    git -C "$toolkit" tag "$tag"
    # The dist tag is what consumers vendor: `git subtree split --prefix=plugin-dev`
    # yields a ref whose ROOT is plugin-dev/, so it carries neither the `memory`
    # gitlink nor anything else from the toolkit's working environment.
    dist_sha="$(git -C "$toolkit" subtree split -q --prefix=plugin-dev | tail -1)"
    git -C "$toolkit" tag "dist-$tag" "$dist_sha"
}

new_sandbox() {
    # Sets $sandbox, $toolkit, $consumer.
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/install-sandbox.XXXXXX")"
    sandboxes+=("$sandbox")
    toolkit="$sandbox/toolkit"
    consumer="$sandbox/consumer"

    # The two memory remotes are kept distinct (different seed messages, so
    # different shas) to keep the toolkit's gitlink and the consumer's
    # unrelated: assert_clean_vendor has to tell "the toolkit's memory was
    # dropped" apart from "the consumer's memory survived", which it cannot do
    # if both name the same object.

    # Toolkit-side memory remote, standing in for claude-plugin-dev-memory.git.
    git init -q --bare -b main "$sandbox/toolkit-memory-origin.git"
    local seed
    seed="$(mktemp -d "${TMPDIR:-/tmp}/install-sandbox.XXXXXX")"
    git init -q -b main "$seed"
    git_id "$seed"
    git -C "$seed" commit --allow-empty -qm "seed: toolkit memory"
    git -C "$seed" remote add origin "$sandbox/toolkit-memory-origin.git"
    git -C "$seed" push -q -u origin main
    rm -rf "$seed"

    git init -q -b main "$toolkit"
    git_id "$toolkit"
    git -C "$toolkit" commit --allow-empty -qm init
    allow_file git -C "$toolkit" submodule add -q "$sandbox/toolkit-memory-origin.git" memory
    git -C "$toolkit" commit -qm "toolkit: mount memory"
    make_toolkit_release "$toolkit" v1 1.0.0

    # Consumer-side memory remote: unrelated to the toolkit's, same path.
    git init -q --bare -b main "$sandbox/consumer-memory-origin.git"
    seed="$(mktemp -d "${TMPDIR:-/tmp}/install-sandbox.XXXXXX")"
    git init -q -b main "$seed"
    git_id "$seed"
    git -C "$seed" commit --allow-empty -qm "seed: consumer memory"
    git -C "$seed" remote add origin "$sandbox/consumer-memory-origin.git"
    git -C "$seed" push -q -u origin main
    rm -rf "$seed"

    git init -q -b main "$consumer"
    git_id "$consumer"
    git -C "$consumer" commit --allow-empty -qm init
}

# Seeds a consumer, installs (vendoring dist-v1), leaves $settings_json set.
# $1 = settings file content to start from, or "" for none.
install_into_consumer() {
    new_sandbox
    mkdir -p "$consumer/.claude-plugin"
    printf '{"name": "stub-plugin", "version": "0.1.0"}\n' > "$consumer/.claude-plugin/plugin.json"
    printf 'default:\n    @echo hi\n' > "$consumer/justfile"
    settings_json="$consumer/.claude/settings.json"
    if [ -n "$1" ]; then
        mkdir -p "$consumer/.claude"
        printf '%s\n' "$1" > "$settings_json"
    fi
    git -C "$consumer" add -A
    git -C "$consumer" commit -qm "consumer: seed"
    run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh" dist-v1
    assert_eq "$rc" "0" "install.sh exit code"
}

# Report bullets ("  - ...") in the last run's output: one per changed thing,
# so the entry's own line is a count, not a wording.
bullets_of() {
    grep -c '^  - ' <<<"$out" || true
}

# The denyWrite array as one line of JSON, "missing" when there is none.
deny_of() {
    jq -c '.sandbox.filesystem.denyWrite // "missing"' "$1"
}

echo "=== install.sh: denyWrite entry on a fresh settings file ==="
install_into_consumer ""
assert_eq "$(deny_of "$settings_json")" '["./plugin-dev"]' \
    "a fresh install writes the entry once"
# Case 4: the report line.
# vendored dir, justfile import, hooks, and one line for the entry.
assert_eq "$(bullets_of)" "4" "the run that adds the entry reports one more line"
assert_contains "$out" "add claude-plugin-dev toolkit" "a first install prints the first-install steps"
assert_not_contains "$out" "update claude-plugin-dev wiring" "a first install does not print the re-run commit"

# Case 3, continued from the same consumer: the first run above has added the
# entry, so a second run has nothing left to change.
cp "$settings_json" "$sandbox/settings.before"
# A rewrite of identical bytes is invisible to cmp; an mtime older than the
# reference file shows whether the run touched the file at all.
touch -t 200001010000 "$settings_json"
touch -t 200001020000 "$sandbox/settings.ref"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "a re-run exit code"
if ! cmp -s "$sandbox/settings.before" "$settings_json"; then
    fail "a re-run leaves settings.json byte-identical"
fi
assert_eq "$(deny_of "$settings_json")" '["./plugin-dev"]' \
    "a re-run keeps the entry once"
if [ "$settings_json" -nt "$sandbox/settings.ref" ]; then
    fail "a re-run does not rewrite settings.json"
fi
assert_eq "$(bullets_of)" "0" "a re-run reports no changed line"
assert_contains "$out" "already installed, nothing to do" "a re-run reports nothing to do"

echo "=== install.sh: denyWrite entry beside other sandbox keys ==="
original='{
  "permissions": {"allow": ["Bash(ls:*)"]},
  "sandbox": {
    "enabled": true,
    "excludedCommands": ["git"],
    "filesystem": {
      "allowWrite": ["/tmp/scratch"],
      "denyWrite": ["./secrets", "./plugin-dev/", "plugin-dev"]
    }
  }
}'
install_into_consumer "$original"
# The near-misses above are not the entry: only an exact "./plugin-dev" is.
assert_eq "$(deny_of "$settings_json")" '["./secrets","./plugin-dev/","plugin-dev","./plugin-dev"]' \
    "the entry is appended once after the consumer's own paths"
# Everything but the hooks and the denyWrite array is as the consumer left it.
strip='del(.hooks, .sandbox.filesystem.denyWrite)'
assert_eq "$(jq -cS "$strip" "$settings_json")" "$(jq -cS "$strip" <<<"$original")" \
    "every other key and element survives"
assert_eq "$(jq -c '.sandbox | [.enabled, .excludedCommands, .filesystem.allowWrite]' "$settings_json")" \
    '[true,["git"],["/tmp/scratch"]]' "the other sandbox keys keep their values"
assert_eq "$(bullets_of)" "4" "the run reports one line for the entry"

echo "=== install.sh: entry already present beside other paths ==="
present='{"sandbox": {"filesystem": {"denyWrite": ["./plugin-dev", "./secrets"]}}}'
install_into_consumer "$present"
assert_eq "$(deny_of "$settings_json")" '["./plugin-dev","./secrets"]' \
    "an entry already present is not appended again or moved"
# vendored dir, justfile import, hooks: no line for the entry.
assert_eq "$(bullets_of)" "3" "a present entry draws no report line"

echo "=== install.sh: hooks already wired, entry missing (an existing consumer's re-run) ==="
install_into_consumer ""
jq 'del(.sandbox)' "$settings_json" > "$sandbox/settings.new"
cat "$sandbox/settings.new" > "$settings_json"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "the migration re-run exit code"
assert_eq "$(deny_of "$settings_json")" '["./plugin-dev"]' \
    "a wired consumer without the entry gets it"
assert_eq "$(bullets_of)" "1" "only the entry is reported, the hooks being wired"
# A run that does not vendor prints the commit step, not the setup steps.
assert_not_contains "$out" "add claude-plugin-dev toolkit" \
    "a re-run does not print the first-install commit"
# The commit names the files this run wrote: here settings.json alone.
assert_contains "$out" 'git add \.claude/settings\.json$' \
    "a re-run names the one file it changed"
assert_not_contains "$out" 'git add.*justfile' \
    "a re-run that left the justfile alone does not name it"

echo "=== install.sh: vendored, version-guard not wired (a first install stopped after vendoring) ==="
install_into_consumer ""
# The state a first install leaves when it stops between the subtree add and
# the settings write: the toolkit committed, the justfile import written but
# not committed, no settings file.
rm "$settings_json"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "the resumed install exit code"
# The run did not vendor, so it cannot tell a stopped first install from a
# finished one: the commit step, and the manual for whatever setup is left.
assert_contains "$out" "update claude-plugin-dev wiring" \
    "a resumed install prints the commit step"
assert_contains "$out" 'git add \.claude/settings\.json$' \
    "a resumed install names the file it wrote"
assert_contains "$out" 'plugin-dev/README\.md lists the steps\.$' \
    "a resumed install points at the manual for unfinished setup"
assert_not_contains "$out" "add claude-plugin-dev toolkit" \
    "a resumed install does not print the setup steps"

echo "=== install.sh: guard wired, dogfood hooks missing (a hook a later release adds) ==="
install_into_consumer ""
jq 'del(.hooks.SessionStart)
    | .hooks.PreToolUse |= map(select(.hooks[0].command | contains("dogfood.sh") | not))' \
    "$settings_json" > "$sandbox/settings.new"
cat "$sandbox/settings.new" > "$settings_json"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "the dogfood-only re-run exit code"
assert_contains "$out" "wired the version-guard and dogfood hooks" "the dogfood hooks are added"
# Only vendoring prints the setup steps: an established consumer gets the commit step.
assert_contains "$out" "update claude-plugin-dev wiring" "a run adding only other hooks prints the commit step"
assert_not_contains "$out" "add claude-plugin-dev toolkit" \
    "a run adding only other hooks does not print the setup steps"

echo "=== install.sh: fully wired, hand-formatted settings file (a reformat-only rewrite) ==="
install_into_consumer ""
jq --tab . "$settings_json" > "$sandbox/settings.new"
cat "$sandbox/settings.new" > "$settings_json"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "the reformat re-run exit code"
if grep -q 'already installed, nothing to do' <<<"$out"; then
    fail "a run that rewrote the file does not claim nothing to do"
fi
assert_contains "$out" "settings.json (rewritten into jq's format)" "a rewrite is named in the report"

echo "=== install.sh: reformat-only rewrite in a run that reports a justfile change ==="
install_into_consumer ""
jq --tab . "$settings_json" > "$sandbox/settings.new"
cat "$sandbox/settings.new" > "$settings_json"
sed -i.bak '/^import .plugin-dev\/release.just.$/d' "$consumer/justfile"
rm -f "$consumer/justfile.bak"
run_in "$consumer" allow_file env TOOLKIT_URL="$toolkit" bash "$repo_root/plugin-dev/install.sh"
assert_eq "$rc" "0" "the mixed re-run exit code"
assert_contains "$out" "justfile (added import)" "the justfile change is reported"
assert_contains "$out" "settings.json (rewritten into jq's format)" "the rewrite is named beside another entry"
assert_contains "$out" 'git add justfile \.claude/settings\.json$' \
    "a run that wrote both files names both"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\ninstall.sh sandbox scenarios passed\n'
