#!/usr/bin/env bash
# shellcheck shell=bash
# Sourced by dist.sh, check-refs.sh, check-version.sh, dogfood.sh (every mode)
# and release.sh from their own directory, never run on its own. Holds the one
# reading of PLUGIN_DEV_PLUGIN_ROOT.

# plugin_root_sub: set the global `sub` to the plugin's directory relative to
# the repo root, "" for the repo root itself: the variable defaults to `.`, a
# leading ./ is stripped, repeated / collapse, trailing / are stripped and `.`
# becomes empty, so `./plugin`, `plugin//` and `plugin` read alike.
plugin_root_sub() {
    sub="${PLUGIN_DEV_PLUGIN_ROOT:-.}"
    while [[ "$sub" == *//* ]]; do sub="${sub//\/\///}"; done
    while [[ "$sub" == ./* ]]; do sub="${sub#./}"; done
    while [[ "$sub" == */ ]]; do sub="${sub%/}"; done
    [ "$sub" != "." ] || sub=""
}
