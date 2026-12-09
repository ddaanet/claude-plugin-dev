#!/usr/bin/env bash
# Guards what a consumer actually receives. `git subtree pull` copies the
# ROOT tree of whatever ref it is given, so anything sitting beside the
# shipped scripts ships too. Consumers were receiving the toolkit's whole
# working environment -- the `memory` gitlink (which fatals a consumer's
# `git submodule status` repo-wide), `.claude/settings.json` and `CLAUDE.md`
# (which change a consumer agent's behaviour), plus this repo's own justfile,
# docs, plans and tests.
#
# The fix is that consumers pull a dist tree whose root IS plugin-dev/: the
# root justfile exports PLUGIN_DEV_PLUGIN_ROOT=plugin-dev, and dist.sh builds
# the tree from the paths the root `dist.include` lists, relative to
# plugin-dev/. That file is the one list of shipped paths. This test checks the
# working tree against it: every file on disk under plugin-dev/ falls under a
# listed path, so a file added there is shipped only by a deliberate edit to
# dist.include, and one not listed fails here instead of silently staying out
# of the dist tree.
#
# Usage: bash tests/dist-tree-test.sh   (run from repo root)
set -euo pipefail

unset CDPATH   # else `cd` may echo its target into the $(cd … && pwd) capture below
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

failures=0
fail() {
    printf 'FAIL: %s\n' "$1" >&2
    failures=$((failures + 1))
}

# The listed paths, as dist.sh reads them, which also refuses a listed path
# that matches nothing under plugin-dev/.
echo "=== dist.include lists every file under plugin-dev/ ==="
listed=()
scratch="$(mktemp "${TMPDIR:-/tmp}/dist-tree.XXXXXX")"
trap 'rm -f "$scratch"' EXIT
if PLUGIN_DEV_PLUGIN_ROOT=plugin-dev bash plugin-dev/dist.sh paths . > "$scratch"; then
    while IFS= read -r -d '' p; do
        listed+=("$p")
    done < "$scratch"
else
    fail "dist.sh paths refused the root dist.include (or there is none)"
fi

# Asserted against the files on disk, not against a built tree. A tree is built
# from committed history, so a tree-based assertion answers for the previous
# commit -- it would pass on a run where the file being added right now is the
# one left out. Every non-ignored file, tracked or not, is what the next
# `git add` can stage and what the precommit sentinel hashes: read from the
# index instead, a file added after a cached pass would never be checked.
files=0
while IFS= read -r -d '' p; do
    rel="${p#plugin-dev/}"
    files=$((files + 1))
    covered=0
    for l in ${listed[@]+"${listed[@]}"}; do
        case "$rel" in
            "$l" | "$l"/*) covered=1; break ;;
        esac
    done
    [ "$covered" -eq 1 ] || fail "plugin-dev/$rel is not under any path dist.include lists"
    # Migration notes are shipped guidance, one optional note per release.
    # Listing migrations ships the directory, so its filename rule is checked
    # here: anything else under migrations/ is a failure.
    case "$rel" in
        migrations/*)
            [[ "$rel" =~ ^migrations/v[0-9][0-9.]*\.md$ ]] \
                || fail "unexpected file under plugin-dev/migrations/: $rel" ;;
    esac
done < <(git ls-files -z --cached --others --exclude-standard plugin-dev/)

# A shim without its execute bit is skipped by PATH lookup without a word.
echo "=== plugin-dev/bin/claude is executable on disk ==="
[ -f plugin-dev/bin/claude ] && [ -x plugin-dev/bin/claude ] \
    || fail "plugin-dev/bin/claude is not an executable file on disk"

# Consumers call shipped scripts as `plugin-dev/<name>`, with no `bash` before
# them, and a script without its execute bit fails there with "Permission
# denied". The rule, not a list: every shipped file whose first two bytes are
# `#!` must be executable on disk.
echo "=== every shipped #! file is executable on disk ==="
shebang_count=0
while IFS= read -r -d '' p; do
    [ -f "$p" ] || continue
    if [ "$(head -c 2 "$p")" = '#!' ]; then
        shebang_count=$((shebang_count + 1))
        [ -x "$p" ] || fail "$p starts with #! but is not executable on disk"
    fi
done < <(git ls-files -z --cached --others --exclude-standard plugin-dev/)

# Named separately from the exact-set check above: this is the specific
# breakage consumers reported, and a bare `git submodule status` in a
# consumer fatals repo-wide on an unregistered gitlink.
echo "=== plugin-dev/ carries no submodule gitlink ==="
# On disk a gitlink, or a nested repository not yet added, is a directory where
# the listing otherwise holds files only.
nested=""
while IFS= read -r -d '' p; do
    [ -d "$p" ] && nested+="$p"$'\n'
done < <(git ls-files -z --cached --others --exclude-standard plugin-dev/)
if [ -n "$nested" ]; then
    fail "plugin-dev/ contains a gitlink (breaks consumers' git submodule status)"
fi

if [ "$failures" -ne 0 ]; then
    printf '\n%d dist-tree assertion(s) failed\n' "$failures" >&2
    exit 1
fi
echo
echo "dist tree ok ($files files under ${#listed[@]} listed paths, $shebang_count #! files all executable, no gitlink)"
