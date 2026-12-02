#!/usr/bin/env bash
# shellcheck shell=bash  # sourced, never run: dogfood.sh sync sources it
# shellcheck disable=SC2154  # $work is set by the sourcing dogfood.sh
# Sourced by dogfood.sh, on its sync path only, from its own directory and into
# its shell. Not run on its own. Holds list_ignored, which reads $work, the
# scratch directory dogfood.sh sets before it calls it. Executable like every
# shipped file that starts with #!.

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
