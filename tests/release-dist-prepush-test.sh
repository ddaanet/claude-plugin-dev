#!/usr/bin/env bash
# End-to-end test of release.sh's build-and-validate step, which runs once the
# release commit and tag exist and before main is moved or anything is pushed:
# in release mode a refused tree, a failed validation or a dist commit that
# cannot be made undoes the release commit and tag; in resume mode nothing is
# undone; a dist that already landed is taken as it stands, with no validation.
# Same fixture shape as release-dist-resume-test.sh: origins are local bare
# repos, `gh` is a stub on PATH, and so is `claude`, which logs its argv and
# fails from its CLAUDE_FAIL_FROM-th call on, so a validation passes in the
# pre-flight (call 1) and fails on the release commit (call 2). The fixture
# carries a staged `memory` gitlink and a dirty TASK.md, which the release
# commit takes.
#
# Siblings: release-dist-resume-test.sh, release-dist-publish-test.sh,
# release-dist-refusal-test.sh and release-dist-optin-test.sh.
#
# Usage: bash tests/release-dist-prepush-test.sh   (run from repo root)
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
real_git="$(type -P git)"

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

mem_old=1111111111111111111111111111111111111111
mem_new=2222222222222222222222222222222222222222

new_sandbox() {
    # $1=marketplace entry version, or "" for no entry (first publication).
    # Sets $sandbox, $plugin, $origin, $marketplace; exports MARKETPLACE_DIR,
    # PATH, GH_*, CLAUDE_*. The git wrapper in $sandbox/wrap logs pushes and
    # fails `commit-tree` while FAIL_COMMIT_TREE is set, a push of
    # a dist-v tag while FAIL_DIST_TAG is, and `fetch -q origin dist` while
    # FAIL_DIST_FETCH is. The claude stub fails
    # from call number $CLAUDE_FAIL_FROM on, and while CLAUDE_MOVE_HEAD is set
    # commits on top of HEAD in $plugin first.
    local entry_version="$1"
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/release-dist-prepush.XXXXXX")"
    sandboxes+=("$sandbox")
    plugin="$sandbox/plugin"
    origin="$plugin-origin.git"
    marketplace="$sandbox/marketplace"

    mkdir -p "$sandbox/bin" "$sandbox/wrap" "$sandbox/releases"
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
n=$(wc -l < "$CLAUDE_LOG")
if [ -n "${CLAUDE_MOVE_HEAD:-}" ] && [ "$n" -ge 2 ]; then
    git -C "$CLAUDE_MOVE_HEAD" commit -q --allow-empty -m "moved on"
fi
if [ -n "${CLAUDE_FAIL_FROM:-}" ] && [ "$n" -ge "$CLAUDE_FAIL_FROM" ]; then
    echo "claude stub: validation failed" >&2
    exit 1
fi
exit 0
STUB
    cat > "$sandbox/wrap/git" <<STUB
#!/bin/sh
if [ "\$*" = "fetch -q origin dist" ] && [ -n "\${FAIL_DIST_FETCH:-}" ]; then
    echo "git: stub refusing the dist fetch" >&2
    exit 128
fi
for a in "\$@"; do
    [ "\$a" = push ] && echo "\$*" >> "$sandbox/push.log"
    case "\$a" in dist-v[0-9]*) [ "\$1" = push ] && [ -n "\${FAIL_DIST_TAG:-}" ] && { echo "git: stub refusing the dist tag" >&2; exit 1; } ;; esac
    if [ "\$a" = commit-tree ] && [ -n "\${FAIL_COMMIT_TREE:-}" ]; then
        echo "git: stub refusing commit-tree" >&2
        exit 1
    fi
done
exec "$real_git" "\$@"
STUB
    chmod +x "$sandbox/bin/gh" "$sandbox/bin/claude" "$sandbox/wrap/git"
    export GH_LOG="$sandbox/gh.log"
    export GH_RELEASES="$sandbox/releases"
    export CLAUDE_LOG="$sandbox/claude.log"
    unset CLAUDE_FAIL_FROM CLAUDE_MOVE_HEAD FAIL_COMMIT_TREE
    : > "$GH_LOG"
    : > "$CLAUDE_LOG"
    : > "$sandbox/push.log"
    export PATH="$sandbox/bin:$sandbox/wrap:$base_path"

    git_init "$plugin"
    mkdir -p "$plugin/.claude-plugin" "$plugin/plugin-dev" "$plugin/skills/demo" "$plugin/plans"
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
    printf 'a plan, not shipped\n' > "$plugin/plans/x.md"
    printf 'the task\n' > "$plugin/TASK.md"
    printf '%s\n' .claude-plugin README.md skills > "$plugin/dist.include"
    printf '[submodule "gitlore-memory"]\n\tpath = memory\n\turl = ./memory\n' > "$plugin/.gitmodules"
    cp "$repo_root"/plugin-dev/*.sh "$plugin/plugin-dev/"
    git -C "$plugin" add -A
    git -C "$plugin" update-index --add --cacheinfo "160000,$mem_old,memory"
    git -C "$plugin" commit -qm "init"
    git -C "$plugin" tag -a v1.2.3 -m "Release 1.2.3"
    git -C "$plugin" push -q -u origin main
    git -C "$plugin" push -q origin v1.2.3
    git -C "$plugin" remote set-head origin main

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

forget_setup_pushes() {
    : > "$sandbox/push.log"
}

dirty_the_tree() {
    # What the release commit takes besides the bump: a dirty TASK.md and a
    # memory pointer staged ahead of HEAD.
    printf 'the task, edited after the last commit\n' > "$plugin/TASK.md"
    git -C "$plugin" update-index --cacheinfo "160000,$mem_new,memory"
}

state_snapshot() {
    # Everything a refused release must put back, as one string: HEAD and the
    # branch, local tags, the manifest and TASK.md bytes, the status (which
    # shows what is staged and what is not), the memory index entry, origin's
    # refs, the marketplace file.
    printf 'head %s\nbranch %s\ntags %s\nstatus\n%s\nindex %s\norigin\n%s\nmarketplace %s\n' \
        "$(git -C "$plugin" rev-parse HEAD)" \
        "$(git -C "$plugin" symbolic-ref --short HEAD)" \
        "$(git -C "$plugin" tag --list | sort | tr '\n' ' ')" \
        "$(git -C "$plugin" status --porcelain=v1)" \
        "$(git -C "$plugin" ls-files -s memory)" \
        "$(git ls-remote "$origin" | sort)" \
        "$(cat "$marketplace/.claude-plugin/marketplace.json")"
    cat "$plugin/.claude-plugin/plugin.json"
    if [ -f "$plugin/TASK.md" ]; then cat "$plugin/TASK.md"; else echo "no TASK.md"; fi
}

origin_sha() {
    # $1=full ref name. Empty when origin lacks it.
    git ls-remote "$origin" "$1" | cut -f1
}

claude_calls() {
    wc -l < "$CLAUDE_LOG" | tr -d ' '
}

assert_nothing_public() {
    # $1=label. Neither a push nor a gh call happened, and origin has no dist.
    assert_eq "$(cat "$sandbox/push.log")" "" "$1: no push was attempted"
    assert_eq "$(cat "$GH_LOG")" "" "$1: gh not called"
    assert_eq "$(origin_sha refs/heads/dist)" "" "$1: no dist branch on origin"
}

assert_released() {
    # $1=version $2=label. The release reached origin with its dist commit.
    local v="$1" tip
    tip="$(origin_sha refs/heads/dist)"
    assert_eq "$(git -C "$origin" log -1 --format=%s "$tip" 2>/dev/null || true)" \
        "dist v$v from $(git -C "$origin" rev-parse "refs/tags/v$v^{commit}" 2>/dev/null || true)" \
        "$2: dist commit names the release commit"
    assert_eq "$(origin_sha "refs/tags/dist-v$v")" "$tip" "$2: dist tag at the dist tip"
    assert_eq "$(origin_sha refs/heads/main)" "$(origin_sha "refs/tags/v$v^{}")" \
        "$2: origin's main is the release commit"
}

echo "=== a validation that fails on the release commit undoes it, on every start ==="
for start in main dev first; do
    case "$start" in
        first) new_sandbox ""
               git -C "$plugin" tag -d v1.2.3 >/dev/null
               git -C "$plugin" push -q origin :refs/tags/v1.2.3
               v=1.2.3; cmd=(bash plugin-dev/release.sh) ;;
        dev)   new_sandbox "1.2.3"
               git -C "$plugin" checkout -q -b dev
               v=1.2.4; cmd=(bash plugin-dev/release.sh patch) ;;
        main)  new_sandbox "1.2.3"
               v=1.2.4; cmd=(bash plugin-dev/release.sh patch) ;;
    esac
    dirty_the_tree
    forget_setup_pushes
    before="$(state_snapshot)"
    CLAUDE_FAIL_FROM=2 run_in "$plugin" "${cmd[@]}"
    assert_eq "$rc" "1" "$start: exit code"
    assert_eq "$(claude_calls)" "2" "$start: validated in the pre-flight, then failed on the release commit"
    assert_contains "$out" "claude plugin validate" "$start: the error names the validation"
    assert_contains "$out" "run the same command again" "$start: the hint says to run it again"
    assert_eq "$(state_snapshot)" "$before" "$start: HEAD, tags, manifest, TASK.md and memory pointer as before"
    assert_nothing_public "$start"
    run_in "$plugin" "${cmd[@]}"
    assert_eq "$rc" "0" "$start: the same command, cause gone: exit code"
    assert_released "$v" "$start: retried"
    if [ "$start" != first ]; then
        assert_eq "$(git -C "$origin" ls-tree "refs/tags/v$v" memory | cut -f1)" "160000 commit $mem_new" \
            "$start: the retried release commit records the staged memory pointer"
        assert_eq "$(git -C "$origin" show "refs/tags/v$v:TASK.md")" "the task, edited after the last commit" \
            "$start: the retried release commit takes the dirty TASK.md"
    fi
done

echo "=== a tree refused on the release commit undoes it ==="
new_sandbox "1.2.3"
printf 'TASK.md\n' >> "$plugin/dist.include"
git -C "$plugin" commit -qam "ship TASK.md"
git -C "$plugin" push -q origin main
rm "$plugin/TASK.md"
forget_setup_pushes
before="$(state_snapshot)"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "refused tree: exit code"
assert_contains "$out" "TASK.md" "refused tree: names the missing path"
assert_eq "$(claude_calls)" "1" "refused tree: validated in the pre-flight only"
assert_eq "$(state_snapshot)" "$before" "refused tree: everything as before"
assert_nothing_public "refused tree"
git -C "$plugin" checkout -q -- TASK.md
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "refused tree: the same command, cause gone: exit code"
assert_released 1.2.4 "refused tree: retried"

echo "=== a dist commit that cannot be made undoes the release commit ==="
new_sandbox "1.2.3"
dirty_the_tree
forget_setup_pushes
before="$(state_snapshot)"
FAIL_COMMIT_TREE=1 run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "no dist commit: exit code"
assert_contains "$out" "dist commit" "no dist commit: the error names it"
assert_eq "$(state_snapshot)" "$before" "no dist commit: everything as before"
assert_nothing_public "no dist commit"
run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "0" "no dist commit: the same command, cause gone: exit code"
assert_released 1.2.4 "no dist commit: retried"

echo "=== HEAD past the release commit: nothing is undone, and the error says so ==="
new_sandbox "1.2.3"
forget_setup_pushes
CLAUDE_MOVE_HEAD="$plugin" CLAUDE_FAIL_FROM=2 run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "moved HEAD: exit code"
assert_contains "$out" "nothing was undone" "moved HEAD: the error says nothing was undone"
assert_eq "$(git -C "$plugin" log -1 --format=%s)" "moved on" "moved HEAD: the later commit stays"
assert_eq "$(git -C "$plugin" rev-parse -q --verify 'refs/tags/v1.2.4^{commit}')" \
    "$(git -C "$plugin" rev-parse HEAD~1)" "moved HEAD: the tag stays on the release commit"
assert_nothing_public "moved HEAD"

echo "=== a resume that fails validation keeps the commit and the tag ==="
new_sandbox "1.2.3"
cat > "$origin/hooks/pre-receive" <<'HOOK'
#!/bin/sh
while read -r old new ref; do
    [ "$ref" != refs/heads/main ] || exit 1
done
HOOK
chmod +x "$origin/hooks/pre-receive"
run_in "$plugin" bash plugin-dev/release.sh patch
rm -f "$origin/hooks/pre-receive"
assert_eq "$rc" "1" "resume setup: the release stopped at the main push"
before="$(state_snapshot)"
: > "$CLAUDE_LOG"
: > "$sandbox/push.log"
CLAUDE_FAIL_FROM=1 run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "1" "failed resume: exit code"
assert_contains "$out" "resume-release" "failed resume: the hint names resume-release"
assert_eq "$(state_snapshot)" "$before" "failed resume: commit, tag and tree kept"
assert_eq "$(cat "$sandbox/push.log")" "" "failed resume: nothing pushed"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "failed resume: the next resume: exit code"
assert_released 1.2.4 "failed resume: finished"

echo "=== a resume that fails validation with main and the tag public does not deny it ==="
new_sandbox "1.2.3"
cat > "$origin/hooks/pre-receive" <<'HOOK'
#!/bin/sh
while read -r old new ref; do
    [ "$ref" != refs/heads/dist ] || exit 1
done
HOOK
chmod +x "$origin/hooks/pre-receive"
run_in "$plugin" bash plugin-dev/release.sh patch
rm -f "$origin/hooks/pre-receive"
assert_eq "$rc" "1" "public setup: the release stopped at the dist push"
assert_eq "$(origin_sha refs/heads/main)" "$(git -C "$plugin" rev-parse HEAD)" "public setup: main is on origin"
assert_eq "$(origin_sha refs/tags/v1.2.4)" "$(git -C "$plugin" rev-parse v1.2.4)" "public setup: the tag is on origin"
before="$(state_snapshot)"
: > "$sandbox/push.log"
CLAUDE_FAIL_FROM=1 run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "1" "public resume: exit code"
assert_eq "$(grep -cE 'nothing is public|nothing was pushed' <<<"$out" || true)" "0" \
    "public resume: the output does not say nothing is public"
assert_contains "$out" "just resume-release" "public resume: the hint names resume-release"
assert_eq "$(state_snapshot)" "$before" "public resume: commit, tag, tree and origin kept"
assert_eq "$(cat "$sandbox/push.log")" "" "public resume: nothing pushed"
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "public resume: the next resume: exit code"
assert_released 1.2.4 "public resume: finished"

echo "=== a failed fetch of dist keeps the commit and the tag and names the resume ==="
# The refspec covers main alone, so the pre-flight's fetch leaves the dist tip
# absent here and prepare_dist has to fetch it.
new_sandbox "1.2.3"
git -C "$plugin" config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main'
older="$(git -C "$origin" -c user.name=t -c user.email=t@example.com commit-tree 'main^{tree}' -m "dist v1.2.3 from elsewhere")"
git -C "$origin" update-ref refs/heads/dist "$older"
forget_setup_pushes
for run in patch --resume; do
    FAIL_DIST_FETCH=1 run_in "$plugin" bash plugin-dev/release.sh "$run"
    assert_eq "$rc" "1" "failed fetch, $run: exit code"
    assert_contains "$out" "stub refusing the dist fetch" "failed fetch, $run: it is the fetch that failed"
    assert_contains "$out" "just resume-release" "failed fetch, $run: the hint names resume-release"
    assert_eq "$(git -C "$plugin" log -1 --format=%s)" "release: 1.2.4" "failed fetch, $run: the commit is kept"
    assert_eq "$(git -C "$plugin" rev-parse -q --verify 'refs/tags/v1.2.4^{commit}')" \
        "$(git -C "$plugin" rev-parse HEAD)" "failed fetch, $run: the tag is kept"
    assert_eq "$(cat "$sandbox/push.log")" "" "failed fetch, $run: nothing pushed"
done
run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "failed fetch: the next resume: exit code"
assert_released 1.2.4 "failed fetch: finished"

echo "=== a resume whose dist already landed validates nothing ==="
new_sandbox "1.2.3"
FAIL_DIST_TAG=1 run_in "$plugin" bash plugin-dev/release.sh patch
assert_eq "$rc" "1" "landed setup: the release stopped at the dist tag"
assert_eq "$([ -n "$(origin_sha refs/heads/dist)" ] && echo yes || echo no)" "yes" "landed setup: dist is on origin"
: > "$CLAUDE_LOG"
CLAUDE_FAIL_FROM=1 run_in "$plugin" bash plugin-dev/release.sh --resume
assert_eq "$rc" "0" "landed resume: exit code"
assert_eq "$(claude_calls)" "0" "landed resume: claude never called"
assert_released 1.2.4 "landed resume"

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nall release dist prepush scenarios passed\n'
