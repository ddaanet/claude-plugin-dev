#!/usr/bin/env bash
# End-to-end test of release.sh against real git repos in a temp dir.
# No network: origins are local bare repos and gh is a stub on PATH.
#
# Scope: what a release does with the manifests release.manifests lists -- the
# release commit and tag carry each at the new version (read from the tag's
# commit, never from disk), an executable manifest staying executable, a path
# with a space, named - or -x.json, or ending in a space, a first release, a
# refused release commit rolling the extras back with the main manifest, resume
# after a stopped push, and resume refusing a hand-made tag whose commit carries
# mismatched manifests.
# Siblings: release-manifests-test.sh (the refusals) and the other
# tests/release-*-test.sh suites.
#
# Usage: bash tests/release-manifests-bump-test.sh   (run from repo root)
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
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/release-manifests-bump.XXXXXX")"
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

market_version() {
    jq -r '.plugins[] | select(.name=="fixture") | .version' \
        "$marketplace/.claude-plugin/marketplace.json"
}

make_virgin() {
    # Strips the fixture's release history: no v* tag locally or on origin.
    # The manifest and every extra already hold 1.2.3.
    git -C "$plugin" tag -d v1.2.3 >/dev/null
    git -C "$plugin" push -q origin :refs/tags/v1.2.3
}

echo "=== release: an ordinary release tags a commit carrying every manifest at the new version ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.3
write_manifest other/manifest.json 1.2.3
set_list "vibe/plugin.json" "other/manifest.json"
commit_push "extra manifests"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "ordinary release exit code ($out)"
assert_eq "$(tag_version v1.2.4 .claude-plugin/plugin.json)" "1.2.4" "ordinary release: the tag holds the main manifest at 1.2.4"
assert_eq "$(tag_version v1.2.4 vibe/plugin.json)" "1.2.4" "ordinary release: the tag holds vibe/plugin.json at 1.2.4"
assert_eq "$(tag_version v1.2.4 other/manifest.json)" "1.2.4" "ordinary release: the tag holds other/manifest.json at 1.2.4"
assert_eq "$(git -C "$plugin" diff-tree --no-commit-id --name-status -r 'v1.2.4^{commit}' | sort)" \
    "$(printf 'M\t.claude-plugin/plugin.json\nM\tother/manifest.json\nM\tvibe/plugin.json')" \
    "ordinary release: one commit changes the three manifests and nothing else"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "ordinary release leaves the tree clean"
assert_eq "$(git -C "$plugin" ls-remote origin refs/tags/v1.2.4 | wc -l | tr -d ' ')" "1" "ordinary release pushed the tag"

echo "=== release: an extra manifest path containing a space ==="
new_sandbox "1.2.3"
write_manifest "my dir/my manifest.json" 1.2.3
set_list "my dir/my manifest.json"
commit_push "extra manifest with a space"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "spaced path exit code ($out)"
assert_eq "$(tag_version v1.2.4 "my dir/my manifest.json")" "1.2.4" "spaced path: the tag holds the extra at 1.2.4"
assert_eq "$(git -C "$plugin" diff-tree --no-commit-id --name-only -r 'v1.2.4^{commit}' | sort)" \
    "$(printf '.claude-plugin/plugin.json\nmy dir/my manifest.json')" "spaced path: the release commit carries both"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "spaced path leaves the tree clean"

echo "=== release: the bump keeps an executable manifest's mode and leaves no temp file ==="
new_sandbox "1.2.3"
write_manifest run.json 1.2.3
chmod 755 "$plugin/run.json"
set_list "run.json"
commit_push "executable extra manifest"
assert_eq "$(git -C "$plugin" ls-tree HEAD run.json | cut -d' ' -f1)" "100755" "fixture: run.json is tracked 100755"
mkdir "$sandbox/tmp"
TMPDIR="$sandbox/tmp" run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "executable manifest exit code ($out)"
assert_eq "$(git -C "$plugin" ls-tree 'v1.2.4^{commit}' run.json | cut -d' ' -f1)" "100755" "executable manifest: the release commit keeps 100755"
assert_eq "$(tag_version v1.2.4 run.json)" "1.2.4" "executable manifest: bumped"
assert_eq "$(find "$sandbox/tmp" -mindepth 1 | wc -l | tr -d ' ')" "0" "executable manifest: no temp file left behind"

for odd in "-" "-x.json" "trail.json "; do
    echo "=== release: a manifest named '$odd' is bumped ==="
    new_sandbox "1.2.3"
    write_manifest "$odd" 1.2.3
    set_list "$odd"
    commit_push "manifest named $odd"
    run_in "$plugin" bash plugin-dev/release.sh patch < /dev/null
    assert_eq "$rc" "0" "name '$odd': exit code ($out)"
    assert_eq "$(tag_version v1.2.4 "$odd")" "1.2.4" "name '$odd': the tag holds it at 1.2.4"
    assert_eq "$(git -C "$plugin" status --porcelain)" "" "name '$odd': leaves the tree clean"
done

echo "=== release: a first release with equal extras tags HEAD and writes nothing new ==="
new_sandbox ""
write_manifest vibe/plugin.json 1.2.3
set_list "vibe/plugin.json"
commit_push "extra manifest"
make_virgin
head_before="$(git -C "$plugin" rev-parse HEAD)"
run_in "$plugin" bash plugin-dev/release.sh
assert_eq "$rc" "0" "first release exit code ($out)"
assert_eq "$(git -C "$plugin" rev-parse HEAD)" "$head_before" "first release makes no commit"
assert_eq "$(git -C "$plugin" rev-parse 'v1.2.3^{commit}')" "$head_before" "first release tags HEAD"
assert_eq "$(tag_version v1.2.3 vibe/plugin.json)" "1.2.3" "first release: the extra stays at 1.2.3"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "first release leaves the tree clean"

echo "=== release: a first release with an unequal extra is refused ==="
new_sandbox ""
write_manifest vibe/plugin.json 1.2.2
set_list "vibe/plugin.json"
commit_push "extra manifest behind"
make_virgin
head_before="$(git -C "$plugin" rev-parse HEAD)"
run_in "$plugin" bash plugin-dev/release.sh
assert_eq "$rc" "1" "first release, unequal extra: exit code"
assert_contains "$out" "vibe/plugin.json" "first release, unequal extra: names the extra"
assert_eq "$(git -C "$plugin" tag --list 'v*')" "" "first release, unequal extra: creates no tag"
assert_eq "$(git -C "$plugin" rev-parse HEAD)" "$head_before" "first release, unequal extra: commits nothing"
assert_eq "$(cat "$GH_LOG")" "" "first release, unequal extra: must not call gh"

echo "=== release: a refused release commit rolls the extras back with the manifest ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.3
write_manifest "my dir/my manifest.json" 1.2.3
set_list "vibe/plugin.json" "my dir/my manifest.json"
commit_push "extra manifests"
head_before="$(git -C "$plugin" rev-parse HEAD)"
# The hook records what the release commit stages, then refuses it.
export STAGED_LOG="$sandbox/staged.log"
cat > "$plugin/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
git diff --cached --name-only > "$STAGED_LOG"
echo "pre-commit: refusing" >&2
exit 1
HOOK
chmod +x "$plugin/.git/hooks/pre-commit"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "refused commit exit code"
assert_contains "$out" "commit gate refused" "refused commit names what failed"
assert_eq "$(sort "$STAGED_LOG")" \
    "$(printf '.claude-plugin/plugin.json\nmy dir/my manifest.json\nvibe/plugin.json')" \
    "refused commit: the one release commit stages every manifest"
assert_eq "$(git -C "$plugin" rev-parse HEAD)" "$head_before" "refused commit commits nothing"
assert_eq "$(git -C "$plugin" tag --list 'v1.2.4')" "" "refused commit creates no tag"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "refused commit leaves the worktree and index equal to HEAD"
assert_eq "$(jq -r .version "$plugin/vibe/plugin.json")" "1.2.3" "refused commit restores vibe/plugin.json"
assert_eq "$(jq -r .version "$plugin/my dir/my manifest.json")" "1.2.3" "refused commit restores the spaced extra"
rm -f "$plugin/.git/hooks/pre-commit"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "re-run after a refused commit exit code ($out)"
assert_eq "$(tag_version v1.2.4 vibe/plugin.json)" "1.2.4" "re-run: the tag holds vibe/plugin.json at 1.2.4"
assert_eq "$(tag_version v1.2.4 "my dir/my manifest.json")" "1.2.4" "re-run: the tag holds the spaced extra at 1.2.4"

echo "=== resume: completes a release whose push was rejected, extras included ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.3
set_list "vibe/plugin.json"
commit_push "extra manifest"
cat > "$plugin/.git/hooks/pre-push" <<'HOOK'
#!/bin/sh
echo "pre-push: refusing" >&2
exit 1
HOOK
chmod +x "$plugin/.git/hooks/pre-push"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "stopped release exit code"
assert_contains "$out" "pre-push: refusing" "stopped release shows the hook's words"
assert_eq "$(tag_version v1.2.4 vibe/plugin.json)" "1.2.4" "stopped release: the local tag holds the extra at 1.2.4"
tag_before_resume="$(git -C "$plugin" rev-parse v1.2.4)"
rm -f "$plugin/.git/hooks/pre-push"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "resume exit code ($out)"
assert_eq "$(git -C "$plugin" rev-parse v1.2.4)" "$tag_before_resume" "resume left the tag object untouched"
assert_eq "$(git -C "$plugin" ls-remote origin refs/tags/v1.2.4 | wc -l | tr -d ' ')" "1" "resume pushed the tag"
assert_eq "$(git -C "$plugin" show origin/main:vibe/plugin.json | jq -r .version)" "1.2.4" "resume: origin's main carries the extra at 1.2.4"
assert_contains "$out" "Release v1.2.4 complete" "resume summary"
assert_eq "$(git -C "$plugin" status --porcelain)" "" "resume leaves the tree clean"

echo "=== resume: a hand-made tag over mismatched manifests is refused, naming its commit ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.3
set_list "vibe/plugin.json"
commit_push "extra manifest"
# A hand bump of the main manifest alone: no release made this commit.
jq '.version = "1.2.4"' "$plugin/.claude-plugin/plugin.json" > "$plugin/m.tmp"
mv "$plugin/m.tmp" "$plugin/.claude-plugin/plugin.json"
git -C "$plugin" commit -qam "hand bump"
git -C "$plugin" tag -a v1.2.4 -m "Release 1.2.4"
hand_commit="$(git -C "$plugin" rev-parse 'v1.2.4^{commit}')"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "1" "hand-made tag exit code"
assert_contains "$out" "nothing was done" "hand-made tag: refusal says nothing was done"
assert_contains "$out" "vibe/plugin.json" "hand-made tag: names the mismatched extra"
assert_contains "$out" "$(git -C "$plugin" rev-parse --short "$hand_commit")" "hand-made tag: the hint names the tag's commit"
assert_eq "$(git -C "$plugin" ls-remote origin refs/tags/v1.2.4 | wc -l | tr -d ' ')" "0" "hand-made tag is not pushed"
assert_eq "$(git -C "$plugin" rev-parse 'v1.2.4^{commit}')" "$hand_commit" "hand-made tag is not moved"
assert_eq "$(cat "$GH_LOG")" "" "hand-made tag: must not call gh"

echo "=== resume: the tag's commit is checked, not a later HEAD that fixes the extra ==="
new_sandbox "1.2.3"
write_manifest vibe/plugin.json 1.2.3
set_list "vibe/plugin.json"
commit_push "extra manifest"
jq '.version = "1.2.4"' "$plugin/.claude-plugin/plugin.json" > "$plugin/m.tmp"
mv "$plugin/m.tmp" "$plugin/.claude-plugin/plugin.json"
git -C "$plugin" commit -qam "hand bump"
git -C "$plugin" tag -a v1.2.4 -m "Release 1.2.4"
hand_commit="$(git -C "$plugin" rev-parse 'v1.2.4^{commit}')"
# A later commit brings the extra to 1.2.4, so HEAD alone passes the check.
write_manifest vibe/plugin.json 1.2.4
git -C "$plugin" commit -qam "fix the extra"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "1" "later HEAD fixes the extra: exit code"
assert_contains "$out" "nothing was done" "later HEAD fixes the extra: refusal says nothing was done"
assert_contains "$out" "vibe/plugin.json" "later HEAD fixes the extra: names the mismatched extra"
assert_eq "$(git -C "$plugin" ls-remote origin refs/tags/v1.2.4 | wc -l | tr -d ' ')" "0" "later HEAD fixes the extra: the tag is not pushed"
assert_eq "$(git -C "$plugin" rev-parse 'v1.2.4^{commit}')" "$hand_commit" "later HEAD fixes the extra: the tag is not moved"
assert_eq "$(cat "$GH_LOG")" "" "later HEAD fixes the extra: must not call gh"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall %s scenarios passed\n' "$(basename "$0" -test.sh)"
