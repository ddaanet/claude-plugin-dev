#!/usr/bin/env bash
# Runs every tests/*-test.sh suite for `just precommit`, eight at a time, one
# per vCPU. Run from the repo root.
#
# Parallel is safe because each suite builds its fixtures under its own mktemp
# directory and only reads the repo, so none sees another's state. Each one's
# output goes to its own log, printed whole in glob order once all have
# finished, so no two suites' lines interleave. Exits 1 after listing the
# suites that failed.
set -euo pipefail

# The root justfile exports PLUGIN_DEV_PLUGIN_ROOT=plugin-dev for this repo's
# own release. Suites build fixture plugins at their own roots and set the
# setting where a scenario wants it, so none inherits this repo's value.
unset PLUGIN_DEV_PLUGIN_ROOT

logs=$(mktemp -d "${TMPDIR:-/tmp}/run-suites.XXXXXX")
trap 'rm -rf "$logs"' EXIT
export logs
# shellcheck disable=SC2016  # the inner bash expands $logs and $1, not this one
printf '%s\0' tests/*-test.sh | xargs -0 -n1 -P8 bash -c '
    log="$logs/$(basename "$1")"
    bash "$1" > "$log.out" 2>&1 || : > "$log.failed"
' _

failed=()
for t in tests/*-test.sh; do
    cat "$logs/$(basename "$t").out"
    if [ -e "$logs/$(basename "$t").failed" ]; then
        failed+=("$t")
    fi
done
if [ "${#failed[@]}" -gt 0 ]; then
    printf 'run-suites: failed suites:\n' >&2
    printf '  %s\n' "${failed[@]}" >&2
    exit 1
fi
