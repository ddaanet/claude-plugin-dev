#!/usr/bin/env bash
# End-to-end tests of release.just's `update-plugin-dev` recipe (and the
# update.sh it runs) against real git repos in a temp dir. No network: the
# toolkit and its "memory" submodule are local bare repos. install.sh's
# initial `subtree add` is covered by install-test.sh.
#
# Usage: bash tests/update-plugin-dev-test.sh   (run from repo root)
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

# The consumer-visible half of the leak: an unregistered gitlink under
# plugin-dev/ fatals a bare `git submodule status` for the WHOLE repo, even
# though every submodule the consumer itself registered is fine. Asserted on
# both call sites, since either can be the one that vendors.
assert_clean_vendor() {
    # $1=consumer dir, $2=label
    # Captured, then searched: piped into grep -q under pipefail, git can take
    # SIGPIPE on an early match and a present gitlink would read as absent.
    local vendor_index
    vendor_index="$(git -C "$1" ls-files -s plugin-dev/)"
    if grep -q '^160000' <<<"$vendor_index"; then
        fail "$2: vendored tree carries a gitlink"
    fi
    run_in "$1" git submodule status
    assert_eq "$rc" "0" "$2: consumer's bare git submodule status stays clean"
}

# Advances the fixture toolkit repo (shaped like this repo: a `memory`
# submodule mounted at top level, consumer-facing files under plugin-dev/) by one
# commit and cuts both tags a real toolkit release cuts.
make_toolkit_release() {
    local toolkit="$1" tag="$2" version="$3" dist_sha
    mkdir -p "$toolkit/plugin-dev"
    printf '%s\n' "$version" > "$toolkit/plugin-dev/VERSION"
    # The vendored copy is what executes a consumer's update, so ship the
    # real update.sh under test into the fixture's dist lineage.
    cp "$repo_root/plugin-dev/update.sh" "$toolkit/plugin-dev/"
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
    sandbox="$(mktemp -d "${TMPDIR:-/tmp}/update-plugin-dev.XXXXXX")"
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
    seed="$(mktemp -d "${TMPDIR:-/tmp}/update-plugin-dev.XXXXXX")"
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
    seed="$(mktemp -d "${TMPDIR:-/tmp}/update-plugin-dev.XXXXXX")"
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

echo "=== update-plugin-dev: survives a consumer's unrelated memory submodule at the same path ==="
new_sandbox

# Vendor the toolkit first, before the consumer mounts its own memory
# submodule -- the ordering where the initial add has no collision to hit,
# since the consumer has no submodule registered at "memory" yet. The other
# ordering (memory mounted first, then install) is in install-test.sh.
run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
assert_eq "$rc" "0" "initial vendor exit code"
assert_eq "$(cat "$consumer/plugin-dev/VERSION" 2>/dev/null)" "1.0.0" "initial vendor VERSION"

# Consumer mounts its own gitlore memory submodule at the same top-level path
# the toolkit uses internally for its own memory -- the shape where the pull
# has both a toolkit-side gitlink to drop and a consumer-side one to leave
# alone. assert_clean_vendor below checks both halves.
run_in "$consumer" allow_file git submodule add -q "$sandbox/consumer-memory-origin.git" memory
assert_eq "$rc" "0" "consumer memory submodule mount exit code"
git -C "$consumer" commit -qm "consumer: mount memory"

# The toolkit releases a new version.
make_toolkit_release "$toolkit" v2 1.0.1

# A consumer justfile importing THIS repo's real release.just, so the recipe
# under test is the one about to ship, not a copy.
printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev dist-v2
assert_eq "$rc" "0" "update-plugin-dev exit code"
assert_eq "$(cat "$consumer/plugin-dev/VERSION" 2>/dev/null)" "1.0.1" "update-plugin-dev pulled the new VERSION"
assert_eq "$(git -C "$consumer" config --get submodule.memory.url)" \
    "$sandbox/consumer-memory-origin.git" "consumer's own memory submodule registration untouched"
assert_clean_vendor "$consumer" "update-plugin-dev"

echo "=== update-plugin-dev refuses any ref outside the dist lineage ==="
new_sandbox

# A source tag resolves to the toolkit's ROOT tree -- its memory gitlink,
# .claude/, CLAUDE.md, its own justfile. Vendoring one is the leak this whole
# design exists to stop, and it is silent, so the call site must refuse it
# rather than warn. This is what makes the fetch-recursion collision
# unreachable, so it is asserted rather than assumed.
run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
assert_eq "$rc" "0" "vendor for the update-side refusal checks"
printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"
git -C "$consumer" add -A
git -C "$consumer" commit -qm "consumer: vendor + justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev v1
if [ "$rc" -eq 0 ]; then fail "update-plugin-dev accepted a source tag"; fi
assert_contains "$out" "dist-v1" "update-plugin-dev refusal names the dist tag to use"

# A branch ref resolves to the same root tree as a source tag, so it leaks
# identically. It used to be permitted with a warning; nothing about a branch
# makes its tree safe to vendor.
run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev main
if [ "$rc" -eq 0 ]; then fail "update-plugin-dev accepted a branch ref"; fi
assert_contains "$out" "not a dist tag" "branch ref refusal explains why"

echo "=== update-plugin-dev: no ref resolves the newest dist tag ==="
new_sandbox

run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
assert_eq "$rc" "0" "vendor for the no-ref update scenario"
make_toolkit_release "$toolkit" v2 1.0.1
printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev
assert_eq "$rc" "0" "no-ref update exit code"
assert_contains "$out" "dist-v2" "no-ref update names the resolved tag"
assert_eq "$(cat "$consumer/plugin-dev/VERSION" 2>/dev/null)" "1.0.1" "no-ref update pulled the newest VERSION"

# Resolution failure must not fall through to a bogus pull: a remote with no
# dist tags errors out naming the explicit-ref fallback.
git init -q --bare -b main "$sandbox/tagless.git"
run_in "$consumer" allow_file just --set toolkit_url "$sandbox/tagless.git" update-plugin-dev
if [ "$rc" -eq 0 ]; then fail "no-ref update succeeded against a tagless remote"; fi
assert_contains "$out" "dist-vX.Y.Z" "update tagless-remote refusal names the explicit-ref fallback"

echo "=== update-plugin-dev: prints migration notes for the crossed range only ==="
new_sandbox

run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
assert_eq "$rc" "0" "vendor for the migration-notes scenario"

# Notes ship inside the dist lineage. v1.0.0's note lands in the pulled tree
# too, which is what keeps the below-range assertion non-vacuous.
mkdir -p "$toolkit/plugin-dev/migrations"
printf 'NOTE-1.0.0\n' > "$toolkit/plugin-dev/migrations/v1.0.0.md"
printf 'NOTE-1.0.1\n' > "$toolkit/plugin-dev/migrations/v1.0.1.md"
make_toolkit_release "$toolkit" v2 1.0.1
printf 'NOTE-1.0.2\n' > "$toolkit/plugin-dev/migrations/v1.0.2.md"
make_toolkit_release "$toolkit" v3 1.0.2

printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev dist-v3
assert_eq "$rc" "0" "migration-range update exit code"
assert_eq "$(cat "$consumer/plugin-dev/VERSION" 2>/dev/null)" "1.0.2" "migration-range update pulled the newest VERSION"
if [ ! -f "$consumer/plugin-dev/migrations/v1.0.0.md" ]; then
    fail "anchor: below-range note v1.0.0.md missing from the pulled tree"
fi
assert_not_contains "$out" "NOTE-1.0.0" "below-range note not printed"
assert_eq "$(printf '%s\n' "$out" | grep -o 'NOTE-1\.0\.[0-9]*' | tr '\n' ' ')" \
    "NOTE-1.0.1 NOTE-1.0.2 " "in-range notes print in version order"

# A pull that brings migration notes but no VERSION file still knows what it
# pulled: the dist-v* ref names the version, so the crossed range is decided by
# that and the notes print. Skipping them, or only pointing at the directory,
# would leave the human to work out a range the script can state.
echo "=== update-plugin-dev: an incoming tree with notes but no VERSION still prints the crossed notes ==="
new_sandbox

run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
assert_eq "$rc" "0" "vendor for the no-incoming-VERSION scenario"

mkdir -p "$toolkit/plugin-dev/migrations"
printf 'NOTE-1.0.1\n' > "$toolkit/plugin-dev/migrations/v1.0.1.md"
rm "$toolkit/plugin-dev/VERSION"
git -C "$toolkit" add -A
git -C "$toolkit" commit -qm "toolkit: notes, no VERSION"
git -C "$toolkit" tag v1.0.1
git -C "$toolkit" tag dist-v1.0.1 "$(git -C "$toolkit" subtree split -q --prefix=plugin-dev | tail -1)"

printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev dist-v1.0.1
assert_eq "$rc" "0" "no-incoming-VERSION update exit code"
if [ -f "$consumer/plugin-dev/VERSION" ]; then fail "anchor: the pulled tree still carries a VERSION"; fi
assert_contains "$out" "NOTE-1.0.1" "no-incoming-VERSION update prints the crossed note"
assert_not_contains "$out" "version unknown" "no-incoming-VERSION update does not give up on the range"

# From 0.21.0 the version lives in the manifest and VERSION is gone: both the
# copy being replaced and the incoming one are read from
# .claude-plugin/plugin.json, so the crossed notes print with no VERSION on
# either side. (The fallback, a pre-0.21.0 copy holding only VERSION, is every
# scenario above.)
echo "=== update-plugin-dev: versions read from the manifest when there is no VERSION ==="
new_sandbox

manifest_release() {
    # $1=version. A toolkit commit whose plugin-dev/ holds a manifest and no VERSION.
    mkdir -p "$toolkit/plugin-dev/.claude-plugin"
    rm -f "$toolkit/plugin-dev/VERSION"
    printf '{"name": "rig", "version": "%s"}\n' "$1" > "$toolkit/plugin-dev/.claude-plugin/plugin.json"
    git -C "$toolkit" add -A
    git -C "$toolkit" commit -qm "toolkit: manifest $1"
    git -C "$toolkit" tag "v$1"
    git -C "$toolkit" tag "dist-v$1" "$(git -C "$toolkit" subtree split -q --prefix=plugin-dev | tail -1)"
}
manifest_release 1.0.5
run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1.0.5 --squash
assert_eq "$rc" "0" "vendor for the manifest-version scenario"
if [ -f "$consumer/plugin-dev/VERSION" ]; then fail "anchor: the manifest-only copy carries a VERSION"; fi

mkdir -p "$toolkit/plugin-dev/migrations"
printf 'NOTE-1.0.6\n' > "$toolkit/plugin-dev/migrations/v1.0.6.md"
manifest_release 1.0.6
printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
    "$repo_root" > "$consumer/justfile"

run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev dist-v1.0.6
assert_eq "$rc" "0" "manifest-version update exit code"
assert_contains "$out" "NOTE-1.0.6" "manifest-version update prints the crossed note"
assert_not_contains "$out" "version unknown" "manifest-version update knows the old version"
assert_not_contains "$out" "does not match requested ref" "manifest-version update agrees with the ref"

# A prefix the sandbox (or a read-only mount) refuses writes into must stop the
# update before anything is fetched or merged: otherwise the fetch and the squash
# commit land and the merge dies partway on `Read-only file system`, leaving the
# repo mid-merge. chmod a-w stands in for the refusal; it does not bind root.
echo "=== update-plugin-dev: an unwritable plugin-dev/ refuses before touching anything ==="
if [ "$(id -u)" = "0" ]; then
    echo "skipped: running as root, where chmod a-w does not block writes"
else
    new_sandbox
    run_in "$consumer" allow_file git subtree add --prefix=plugin-dev "$toolkit" dist-v1 --squash
    assert_eq "$rc" "0" "vendor for the unwritable-prefix scenario"
    make_toolkit_release "$toolkit" v1.0.1 1.0.1
    printf "import '%s/plugin-dev/release.just'\n\nprecommit:\n    @echo stub-precommit\n\nprerelease: precommit\n" \
        "$repo_root" > "$consumer/justfile"
    git -C "$consumer" add justfile
    git -C "$consumer" commit -qm "consumer: justfile"
    head_before="$(git -C "$consumer" rev-parse HEAD)"
    tree_before="$(git -C "$consumer" ls-files -s)"

    chmod a-w "$consumer/plugin-dev"
    run_in "$consumer" allow_file just --set toolkit_url "$toolkit" update-plugin-dev dist-v1.0.1
    chmod u+w "$consumer/plugin-dev"

    assert_eq "$((rc != 0))" "1" "unwritable-prefix update exits non-zero"
    assert_contains "$out" "write into plugin-dev/ is refused" "unwritable-prefix update names the refusal"
    assert_contains "$out" "at the ! prompt" "unwritable-prefix update says where to run it"
    assert_eq "$(git -C "$consumer" rev-parse HEAD)" "$head_before" "unwritable-prefix update leaves HEAD alone"
    assert_eq "$(git -C "$consumer" ls-files -s)" "$tree_before" "unwritable-prefix update leaves the index alone"
    assert_eq "$(git -C "$consumer" status --porcelain)" "" "unwritable-prefix update leaves the tree clean"
    assert_eq "$(cat "$consumer/plugin-dev/VERSION")" "1.0.0" "unwritable-prefix update leaves VERSION alone"
    if git -C "$consumer" rev-parse -q --verify MERGE_HEAD >/dev/null; then
        fail "unwritable-prefix update left a merge in progress"
    fi
fi

if (( failures > 0 )); then
    printf '\n%d failure(s)\n' "$failures" >&2
    exit 1
fi
printf '\nupdate-plugin-dev scenarios passed\n'
