#!/usr/bin/env bash
# Guards what a consumer actually receives. `git subtree pull` copies the
# ROOT tree of whatever ref it is given, so anything sitting beside the
# shipped scripts ships too. Consumers were receiving the toolkit's whole
# working environment -- the `memory` gitlink (which fatals a consumer's
# `git submodule status` repo-wide), `.claude/settings.json` and `CLAUDE.md`
# (which change a consumer agent's behaviour), plus this repo's own justfile,
# docs, plans and tests.
#
# The fix is that consumers pull a `dist-vX.Y.Z` ref produced by
# `git subtree split --prefix=plugin-dev`, whose root IS plugin-dev/. This test
# pins plugin-dev/'s contents exactly -- the tree the next dist tag is cut from.
# An added file there is shipped to every consumer, so it must be a
# deliberate edit to the list below, not a silent inheritance.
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

# Everything a consumer is meant to receive, and nothing else. Sorted, since
# it is compared against a sorted listing.
expected="$(sort <<'EOF'
LICENSE
README.md
VERSION
.claude-plugin/plugin.json
hooks/hooks.json
bin/claude
check-refs.sh
check-refs-parse.sh
check-size.sh
check-modes.sh
check-frontmatter.sh
exempt-list.sh
check-version.sh
dist.sh
dist-validate.sh
manual/dist-branch.md
manual/dogfood.md
manual/gates.md
manual/check-refs.md
manual/size-check.md
manual/frontmatter-check.md
manual/release-manifests.md
dist-build.sh
dogfood.sh
gates.just
install.sh
release.just
run-bats.sh
update.sh
release.sh
release-dist.sh
release-manifests.sh
release-marketplace.sh
release-preflight.sh
release-publish.sh
release-resume.sh
release-tags.sh
version-guard.sh
EOF
)"

# Asserted against the files on disk, not against `git subtree split` output.
# split reads committed history, so a split-based assertion answers for the
# previous commit -- it would pass on a run where the file being added right now
# is the one that leaks. Every non-ignored file, tracked or not, is what the next
# `git add` can stage and what the precommit sentinel hashes: read from the
# index instead, a file added after a cached pass would never be checked.
echo "=== plugin-dev/ holds exactly the consumer-facing set ==="
actual="$(git ls-files --cached --others --exclude-standard plugin-dev/ | sed 's|^plugin-dev/||' | sort)"

# Migration notes are shipped guidance, one optional note per release. Any
# file of exactly that shape is allowed without editing the list above;
# anything else under migrations/ is still a failure.
migration_notes="$(printf '%s\n' "$actual" | grep '^migrations/' || true)"
if [ -n "$migration_notes" ]; then
    bad="$(printf '%s\n' "$migration_notes" | grep -v '^migrations/v[0-9][0-9.]*\.md$' || true)"
    if [ -n "$bad" ]; then
        fail "unexpected files under plugin-dev/migrations/:"
        printf '%s\n' "$bad" | sed 's/^/    /' >&2
    fi
    actual="$(printf '%s\n' "$actual" | grep -v '^migrations/' || true)"
fi

if [ "$actual" != "$expected" ]; then
    fail "plugin-dev/ does not match the shipped set"
    diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") \
        | sed 's/^/    /' >&2 || true
fi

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
echo "dist tree ok ($(printf '%s\n' "$expected" | wc -l | tr -d ' ') files, $shebang_count #! files all executable, no gitlink)"
