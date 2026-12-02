# shellcheck shell=bash
# shellcheck disable=SC2034,SC2154  # globals shared with release.sh's shell
#
# Sourced by release.sh, never run on its own. The dist branch's half of a
# release: the opt-in probe and the pre-flight that validates the dist tree
# before any commit or tag, and the push of the dist branch and its tag.
#
# It runs in release.sh's shell, so release.sh's `set -euo pipefail` and its
# die/note helpers apply here, and these functions read and set the run's
# globals (`V`, `tag`, `mode`, `dist_on`, `acted`, `release_commit`)
# directly rather than through arguments or output.

dist_preflight() {
    # Release mode, after release_preflight and before bump_commit_tag, so a
    # refusal here leaves no commit and no tag. It runs as its own step because
    # release_preflight returns early on a first release. The tree is checked as
    # it stands at HEAD: the release commit changes .version and takes the root
    # TASK.md and TODO.md as they are on disk, so the tree push_dist ships
    # differs from this one in that string, and in those two files only where
    # dist.include lists them.
    dist_opted_in HEAD
    [ "$dist_on" = 1 ] || return 0
    command -v claude >/dev/null 2>&1 \
        || die "dist.include is present but claude is not on PATH; validation runs claude plugin validate --strict — nothing was done"
    local tree
    tree=$(bash "$here/dist.sh" tree HEAD) \
        || die "the dist tree at HEAD was refused (see dist: lines above) — nothing was done"
    bash "$here/dist.sh" validate "$tree" \
        || die "the dist tree failed claude plugin validate --strict (see output above) — nothing was done"
}

dist_opted_in() {
    # $1 = a commit-ish. Sets dist_on: 1 when that commit carries dist.include,
    # 0 when it does not. dist.sh exits 1 for "not opted in"; any other status
    # is a failure of the probe itself, which must not read as "not opted in".
    local rc=0
    if [ ! -f "$here/dist.sh" ]; then
        # A toolkit vendored without dist.sh predates dist. Such a plugin is
        # refused if it carries dist.include, rather than released without the
        # dist branch it asked for.
        if [ -n "$(git ls-tree --full-tree "$1" -- dist.include)" ]; then
            die "$1 carries dist.include but $here/dist.sh is missing — update the toolkit"
        fi
        dist_on=0
        return
    fi
    bash "$here/dist.sh" enabled "$1" || rc=$?
    case "$rc" in
        0) dist_on=1 ;;
        1) dist_on=0 ;;
        *) die "could not read dist.include from $1 (dist.sh exit $rc) — nothing was done" ;;
    esac
}

push_dist() {
    # Publishes the dist branch and its dist-v$V tag. It runs after push_tag and
    # before create_github_release, so the marketplace never names a ref that is
    # not on origin. The branch and the tag are separate pushes, and the tag push
    # names dist-v$V: the release-dist suite's kill points match on both.
    local tip dist_sha="" landed=0 dist_tag dist_tree parent remote_dist local_dist
    dist_tag="dist-v$V"
    tip=$(ls_remote_sha . refs/heads/dist)
    if [ -n "$tip" ]; then
        git cat-file -e "$tip" 2>/dev/null \
            || git fetch -q origin dist \
            || die "could not fetch origin's dist branch to check it — nothing was pushed to dist"
        # The message is the record of which release commit the branch was built
        # from, so a match means this release's dist already landed.
        if [ "$(git log -1 --format=%s "$tip")" = "dist v$V from $release_commit" ]; then
            landed=1
            dist_sha="$tip"
        fi
    fi
    if [ "$landed" = 0 ]; then
        dist_tree=$(bash "$here/dist.sh" tree "$release_commit") \
            || die "the dist tree for $tag was refused (see dist: lines above) — nothing was pushed to dist"
        # The pre-flight validated HEAD before the bump. A resume has no such
        # check on this tree, so it validates the tree it is about to publish.
        if [ "$mode" = resume ]; then
            bash "$here/dist.sh" validate "$dist_tree" \
                || die "the dist tree for $tag failed claude plugin validate --strict — nothing was pushed to dist"
        fi
        # The commit is reproducible: dates come from $release_commit and the parent is the
        # branch tip, so the same inputs rebuild the same sha on a resume.
        if [ -n "$tip" ]; then
            parent="$tip"
            dist_sha=$(bash "$here/dist.sh" commit "$release_commit" "$dist_tree" "$V" "$parent") \
                || die "dist.sh could not build the dist commit for $tag — nothing was pushed to dist"
        else
            dist_sha=$(bash "$here/dist.sh" commit "$release_commit" "$dist_tree" "$V") \
                || die "dist.sh could not build the dist commit for $tag — nothing was pushed to dist"
        fi
    fi

    # Probed before anything is pushed: a dist-v$V at a sha this run would not
    # publish is refused, and never moved. Local first, then origin.
    local_dist=$(git rev-parse -q --verify "refs/tags/$dist_tag^{commit}") || local_dist=""
    remote_dist=$(ls_remote_sha . "refs/tags/$dist_tag")
    if [ -n "$local_dist" ] && [ "$local_dist" != "$dist_sha" ]; then
        die "local $dist_tag points at $local_dist, not $dist_sha — refusing to move it"
    fi
    if [ -n "$remote_dist" ] && [ "$remote_dist" != "$dist_sha" ]; then
        die "$dist_tag on origin points at $remote_dist, not $dist_sha — refusing to move a published tag"
    fi

    if [ "$landed" = 1 ]; then
        note "dist: already pushed"
    else
        git push origin "$dist_sha:refs/heads/dist" || {
            printf 'hint: the release commit and tag %s are on origin; dist was not pushed.\n' "$tag" >&2
            # shellcheck disable=SC2016  # backticks are literal markdown, not command substitution
            printf '      clear what the push reported above, then run `just resume-release`.\n' >&2
            die "push of dist failed"
        }
        acted=1
        note "dist: pushed"
    fi

    if [ -z "$local_dist" ]; then
        git tag "$dist_tag" "$dist_sha"
    fi
    if [ -n "$remote_dist" ]; then
        # A tag created locally here is a local repair, and counts as an action.
        if [ -z "$local_dist" ]; then
            acted=1
        fi
        note "dist tag $dist_tag: already pushed"
        return
    fi
    git push origin "$dist_tag" || {
        printf 'hint: dist is on origin at %s; the dist tag was not pushed.\n' "$dist_sha" >&2
        # shellcheck disable=SC2016  # backticks are literal markdown, not command substitution
        printf '      clear what the push reported above, then run `just resume-release`.\n' >&2
        die "push of $dist_tag failed"
    }
    acted=1
    note "dist tag $dist_tag: pushed"
}
