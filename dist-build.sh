#!/usr/bin/env bash
# shellcheck shell=bash  # sourced, never run: dogfood.sh and dist.sh source it
# shellcheck disable=SC2154  # $work is set by the sourcing dogfood.sh
# Sourced, from this script's own directory and into the caller's shell, never
# run on its own. Holds list_ignored, which dogfood.sh calls on its sync path
# and which reads $work, the scratch directory dogfood.sh sets before it calls
# it, and the build's two functions, dist_has_build and dist_run_build, which
# dist.sh calls. Executable like every shipped file that starts with #!.

# list_ignored <dir> <prefix>: print, NUL-terminated, the untracked ignored
# entries of the repo at <dir>, then those of each initialised submodule in
# turn, recursively, each entry as /<prefix><entry>, where <prefix> is <dir>
# relative to the root with a trailing slash ("" for the root itself). The
# root's ls-files does not descend into a submodule, whose own ignores would
# otherwise be copied, and git submodule foreach runs its command under sh,
# which has no read -d ''. A submodule is a gitlink, mode 160000 in
# ls-files -s, and is initialised when it holds a .git, file or directory.
# Each git listing goes to its own scratch file under $work and is read from
# there, never through a pipe or a process substitution: as a simple command,
# a git failure ends the script under errexit, which also holds in the
# recursion, called as a plain statement and never as a condition. Reads use
# fd 3, since the recursion runs inside the caller's loop. An entry holding
# * ? [ ] or a backslash, prefix included, ends the script before rsync runs
# or dist/ is touched: rsync reads the first four as wildcards and a backslash
# as an escape only when a wildcard is present, so such names are refused
# rather than escaped.
list_ignored() {
    local dir="$1" prefix="$2" ignored staged entry
    ignored="$(mktemp "$work/ignored.XXXXXX")"
    staged="$(mktemp "$work/staged.XXXXXX")"
    git -C "$dir" ls-files -z -o -i --exclude-standard --directory >"$ignored"
    while IFS= read -r -d '' -u 3 entry; do
        entry="$prefix$entry"
        case "$entry" in
            *'*'* | *'?'* | *'['* | *']'* | *\\*)
                printf "dogfood: ignored entry '%s' holds a pattern character (* ? [ ] or \\\\); sync refused\n" "$entry" >&2
                exit 1
                ;;
        esac
        printf '/%s\0' "$entry"
    done 3<"$ignored"
    git -C "$dir" ls-files -z -s >"$staged"
    while IFS= read -r -d '' -u 3 entry; do
        [[ "${entry%% *}" == 160000 ]] || continue
        entry="${entry#*$'\t'}"
        [[ -e "$dir/$entry/.git" ]] || continue
        list_ignored "$dir/$entry" "$prefix$entry/"
    done 3<"$staged"
}

# dist_has_build <dir>: exit 0 when <dir>'s own justfile has a public recipe
# named build, 1 when it has not, so it reads as a condition. A refusal is not a
# third status: it prints a $dist_prefix: line on stderr and exits the calling
# shell with 1, an explicit exit that an `if` or `||` around the call cannot
# turn into "no". Call it in the calling shell, never inside $( ) or a pipe,
# where that exit would only end the subshell and read as "no". With no justfile
# in <dir> the answer is 1 and just is not needed. A justfile that just cannot
# read, two justfiles just would refuse, or no just on PATH is refused. The
# justfile is named to just, so a parent's is never found, and build is matched
# as a whole word of `just --summary`: not build-docs, not a module's x::build,
# not a [private] recipe, which the summary omits. Every step that can fail is
# tested by hand: under an `if` errexit is off for the whole body.
dist_has_build() {
    local dir="$1" errf summary line
    dist_justfile "$dir"
    [ -n "$dist_jf" ] || return 1
    command -v just >/dev/null 2>&1 \
        || { printf '%s: %s is a justfile but just is not on PATH; the build cannot be detected\n' "$dist_prefix" "${dist_jf##*/}" >&2; exit 1; }
    errf="$(mktemp "${TMPDIR:-/tmp}/dist-build.XXXXXX")" \
        || { printf '%s: could not make a scratch file\n' "$dist_prefix" >&2; exit 1; }
    if ! summary="$(just --justfile "$dist_jf" --working-directory "$dir" --summary 2>"$errf")"; then
        printf '%s: %s does not parse, so its build recipes are unknown\n' "$dist_prefix" "${dist_jf##*/}" >&2
        while IFS= read -r line || [ -n "$line" ]; do
            printf '%s: just: %s\n' "$dist_prefix" "$line" >&2
        done < "$errf"
        rm -f "$errf"
        exit 1
    fi
    rm -f "$errf"
    summary=" ${summary//$'\n'/ } "
    case "$summary" in
        *' build '*) return 0 ;;
    esac
    return 1
}

# dist_run_build <dir>: run `just build`, no arguments, in <dir>, against <dir>'s
# own justfile. The build's stdout goes to stderr: the caller's stdout carries a
# sha. The variables git names as repository-local are unset for it, and
# GIT_LITERAL_PATHSPECS too, so a git command in the build cannot reach the
# repository the caller runs in. A build that fails is refused: a $dist_prefix:
# line on stderr and an explicit exit 1 of the calling shell.
dist_run_build() {
    local dir="$1" rc=0
    dist_justfile "$dir"
    [ -n "$dist_jf" ] || { printf '%s: no justfile in the build directory\n' "$dist_prefix" >&2; exit 1; }
    (
        # shellcheck disable=SC2046  # word-splitting is the point: a var-name list
        unset $(git rev-parse --local-env-vars) GIT_QUARANTINE_PATH GIT_LITERAL_PATHSPECS
        cd "$dir" && exec just --justfile "$dist_jf" --working-directory "$dir" build
    ) 1>&2 || rc=$?
    if [ "$rc" -ne 0 ]; then
        printf '%s: the build (just build) failed with status %s; nothing was built\n' "$dist_prefix" "$rc" >&2
        exit 1
    fi
}

# dist_justfile <dir>: sets dist_jf to <dir>'s one justfile, "" when it has none.
# just takes justfile or .justfile in any letter case, and refuses a directory
# that holds two, so this does too. Names are read NUL-delimited from find.
dist_justfile() {
    local f
    dist_jf=""
    while IFS= read -r -d '' f; do
        [ -f "$f" ] || continue
        if [ -n "$dist_jf" ]; then
            printf '%s: the build directory holds two justfiles, %s and %s, and just refuses a directory like that\n' \
                "$dist_prefix" "${dist_jf##*/}" "${f##*/}" >&2
            exit 1
        fi
        dist_jf="$f"
    done < <(find "$1" -maxdepth 1 \( -iname justfile -o -iname .justfile \) -print0)
}
