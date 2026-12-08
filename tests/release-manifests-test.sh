#!/usr/bin/env bash
# End-to-end test of release.sh against real git repos in a temp dir.
# No network: origins are local bare repos and gh is a stub on PATH.
#
# Scope: the refusals of the release.manifests check (extra_manifests_check) --
# a path not in canonical form, one naming the main manifest, a repeat, a path
# that is not a regular file in the commit, a blob that does not parse, a
# stream of several documents, a .version that is missing or not a non-empty
# string, and one unequal to the manifest's -- each refusing with nothing committed, tagged or published; every
# problem reported before the die; the list read from the commit, never from
# disk; and an absent list releasing as before.
# Siblings: release-manifests-bump-test.sh (the bump, rollback and resume) and
# the other tests/release-*-test.sh suites.
#
# Usage: bash tests/release-manifests-test.sh   (run from repo root)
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

assert_line_has() {
    # $1=haystack $2=first needle $3=second needle $4=label
    # Some one line of the haystack holds both fixed strings: a message may
    # name a file and its version on one line each, but never the version
    # on a line apart from its file, or alone among the output's other lines.
    local line
    while IFS= read -r line; do
        case "$line" in
            *"$2"*"$3"* | *"$3"*"$2"*) return 0 ;;
        esac
    done <<<"$1"
    fail "$4: no output line holds both '$2' and '$3'"
    printf '  --- output ---\n%s\n  --------------\n' "$1" >&2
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
    # $1=marketplace entry version, or "" for no entry (first publication).
    # Sets $sandbox, $plugin, $marketplace; exports MARKETPLACE_DIR, PATH, GH_*.
    local entry_version="$1"
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/release-manifests.XXXXXX")"
    sandboxes+=("$sandbox")
    plugin="$sandbox/plugin"
    marketplace="$sandbox/marketplace"

    # gh stub: records every call, and "remembers" created releases as marker
    # files so `release view` can answer truthfully on a second run.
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
    chmod +x "$sandbox/bin/gh"
    export GH_LOG="$sandbox/gh.log"
    export GH_RELEASES="$sandbox/releases"
    : > "$GH_LOG"
    export PATH="$sandbox/bin:$PATH"

    # Fixture plugin, vendoring the toolkit the way a consumer does.
    git_init "$plugin"
    mkdir -p "$plugin/.claude-plugin" "$plugin/plugin-dev"
    cat > "$plugin/.claude-plugin/plugin.json" <<'JSON'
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

    # Fixture marketplace.
    git_init "$marketplace"
    mkdir -p "$marketplace/.claude-plugin"
    if [ -n "$entry_version" ]; then
        jq -n --arg v "$entry_version" \
            '{plugins: [{name: "fixture", source: {source: "github", repo: "o/fixture"}, version: $v}]}' \
            > "$marketplace/.claude-plugin/marketplace.json"
    else
        jq -n '{plugins: []}' > "$marketplace/.claude-plugin/marketplace.json"
    fi
    git -C "$marketplace" add -A
    git -C "$marketplace" commit -qm "init"
    git -C "$marketplace" push -q -u origin main
    export MARKETPLACE_DIR="$marketplace"
}

write_manifest() {
    # $1=path relative to the plugin root, $2=version. A minimal extra manifest.
    mkdir -p "$(dirname "$plugin/$1")"
    jq -n --arg v "$2" '{name: "extra", version: $v}' > "$plugin/$1"
}

set_list() {
    # Writes release.manifests at the plugin root, one argument per line.
    printf '%s\n' "$@" > "$plugin/release.manifests"
}

commit_push() {
    # $1=message. Commits everything in the plugin and pushes main.
    git -C "$plugin" add -A
    git -C "$plugin" commit -qm "$1"
    git -C "$plugin" push -q origin main
}

tag_version() {
    # $1=tag $2=path. The .version of a manifest as the tag's commit holds it.
    git -C "$plugin" show "$1:$2" | jq -r .version
}

expect_refused() {
    # $1=label. Runs a patch release and asserts it refused with nothing
    # committed, nothing tagged, nothing published and the tree clean.
    local label="$1" head_before
    head_before="$(git -C "$plugin" rev-parse HEAD)"
    run_in "$plugin" bash plugin-dev/release.sh patch
    assert_eq "$rc" "1" "$label: exit code"
    assert_contains "$out" "release.manifests" "$label: names the list file"
    assert_eq "$(git -C "$plugin" rev-parse HEAD)" "$head_before" "$label: commits nothing"
    assert_eq "$(git -C "$plugin" tag --list 'v1.2.4')" "" "$label: creates no tag"
    assert_eq "$(git -C "$plugin" status --porcelain)" "" "$label: leaves the tree clean"
    assert_eq "$(jq -r .version "$plugin/.claude-plugin/plugin.json")" "1.2.3" "$label: leaves the manifest at 1.2.3"
    assert_eq "$(cat "$GH_LOG")" "" "$label: must not call gh"
}

echo "=== release.manifests: a path not in canonical form is refused ==="
for bad in "/abs.json" "./x.json" "a/../b.json" "a//b.json" "x.json/."; do
    new_sandbox "1.2.3"
    # Every spelling resolves to a manifest that exists, so only its form is wrong.
    write_manifest x.json 1.2.3
    write_manifest b.json 1.2.3
    write_manifest a/b.json 1.2.3
    write_manifest abs.json 1.2.3
    set_list "$bad"
    commit_push "list $bad"
    expect_refused "non-canonical path '$bad'"
    assert_contains "$out" "$bad" "non-canonical path '$bad': names the path"
done

echo "=== release.manifests: the main manifest listed as an extra is refused ==="
new_sandbox "1.2.3"
set_list ".claude-plugin/plugin.json"
commit_push "list the main manifest"
expect_refused "main manifest listed"
assert_contains "$out" "plugin.json" "main manifest listed: names the path"

echo "=== release.manifests: a repeated path is refused ==="
new_sandbox "1.2.3"
write_manifest x.json 1.2.3
set_list "x.json" "x.json"
commit_push "list x.json twice"
expect_refused "repeated path"
assert_contains "$out" "x.json" "repeated path: names the path"

echo "=== release.manifests: a path that is not a regular file in the commit is refused ==="
new_sandbox "1.2.3"
set_list "nofile.json"
commit_push "list a missing file"
expect_refused "missing file"
assert_contains "$out" "nofile.json" "missing file: names the path"

new_sandbox "1.2.3"
write_manifest dir.json/inner.json 1.2.3
set_list "dir.json"
commit_push "list a directory"
expect_refused "directory"
assert_contains "$out" "dir.json" "directory: names the path"

new_sandbox "1.2.3"
write_manifest x.json 1.2.3
ln -s x.json "$plugin/link.json"
set_list "link.json"
commit_push "list a symlink"
expect_refused "symlink"
assert_contains "$out" "link.json" "symlink: names the path"

echo "=== release.manifests: a blob that does not parse is refused ==="
new_sandbox "1.2.3"
printf 'not json {\n' > "$plugin/broken.json"
set_list "broken.json"
commit_push "list a broken blob"
expect_refused "unparseable blob"
assert_contains "$out" "broken.json" "unparseable blob: names the path"

echo "=== release.manifests: a .version that is missing or not a non-empty string is refused ==="
for spec in 'missing|{"name": "extra"}' 'number|{"name": "extra", "version": 1}' 'empty|{"name": "extra", "version": ""}'; do
    new_sandbox "1.2.3"
    printf '%s\n' "${spec#*|}" > "$plugin/v.json"
    set_list "v.json"
    commit_push "list v.json with ${spec%%|*} version"
    expect_refused "version ${spec%%|*}"
    assert_contains "$out" "v.json" "version ${spec%%|*}: names the path"
done

echo "=== release.manifests: a .version unequal to the manifest's names both files and both versions ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.2
set_list "vibe/plugin.json"
commit_push "vibe manifest behind"
expect_refused "version mismatch"
assert_line_has "$out" "vibe/plugin.json" "1.2.2" "version mismatch: the extra manifest with its version"
assert_line_has "$out" ".claude-plugin/plugin.json" "1.2.3" "version mismatch: the main manifest with its version"

echo "=== release.manifests: every problem is reported before the refusal ==="
new_sandbox "1.2.3"
printf 'not json {\n' > "$plugin/broken.json"
write_manifest old.json 1.2.2
write_manifest ok.json 1.2.3
set_list "missing.json" "broken.json" "old.json" "ok.json" "/abs.json"
commit_push "several bad entries"
expect_refused "several problems"
assert_contains "$out" "missing.json" "several problems: names the missing file"
assert_contains "$out" "broken.json" "several problems: names the unparseable blob"
assert_contains "$out" "old.json" "several problems: names the mismatched manifest"
assert_contains "$out" "/abs.json" "several problems: names the non-canonical path"

echo "=== release.manifests: a JSON stream of two documents is refused ==="
new_sandbox "1.2.3"
printf '{"version":"1.2.3"} {}\n' > "$plugin/stream.json"
set_list "stream.json"
commit_push "two documents"
expect_refused "two-document stream"
assert_contains "$out" "stream.json" "two-document stream: names the file"
assert_contains "$out" "exactly one JSON object" "two-document stream: says why"

echo "=== release.manifests: the list is read from the commit, not from disk ==="
new_sandbox "1.2.3"
write_manifest e1.json 1.2.3
set_list "e1.json"
commit_push "list e1.json"
# A worktree list naming a missing file, hidden from git status so the tree
# stays clean: read from disk it would refuse; read from HEAD it is never seen.
set_list "e1.json" "nofile.json"
git -C "$plugin" update-index --skip-worktree release.manifests
assert_eq "$(git -C "$plugin" status --porcelain)" "" "fixture: the disk-only list leaves the tree clean"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "disk-only list exit code ($out)"
assert_eq "$(tag_version v1.2.4 e1.json)" "1.2.4" "disk-only list: the tag's e1.json follows the committed list"
assert_eq "$(git -C "$plugin" show v1.2.4:release.manifests)" "e1.json" "disk-only list: the tag holds the committed list"

echo "=== release.manifests: blank lines in the list are skipped ==="
new_sandbox "1.2.3"
write_manifest e1.json 1.2.3
printf '\ne1.json\n\n' > "$plugin/release.manifests"
commit_push "list e1.json between blank lines"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "blank lines exit code ($out)"
assert_eq "$(tag_version v1.2.4 e1.json)" "1.2.4" "blank lines: the listed manifest is bumped"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "blank lines leave the tree clean"

echo "=== release.manifests: an absent list releases as today ==="
new_sandbox "1.2.3"
write_manifest stray.json 1.2.2
commit_push "an unlisted manifest"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "absent list exit code ($out)"
assert_contains "$out" "Release v1.2.4 complete" "absent list summary"
assert_eq "$(git -C "$plugin" diff-tree --no-commit-id --name-status -r HEAD)" \
    "$(printf 'M\t.claude-plugin/plugin.json')" "absent list: the release commit carries the manifest alone"
assert_eq "$(tag_version v1.2.4 stray.json)" "1.2.2" "absent list: an unlisted manifest is left alone"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "absent list leaves the tree clean"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall %s scenarios passed\n' "$(basename "$0" -test.sh)"
