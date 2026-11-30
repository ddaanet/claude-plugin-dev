# Brief: vendored hook scripts are sandbox-writable

From an edify session, 2026-11-28.

## Problem

`install.sh` wires the consumer's `.claude/settings.json` hooks to scripts
inside the vendored tree:

- PreToolUse `Write|Edit`:
  `bash "${CLAUDE_PROJECT_DIR}/plugin-dev/version-guard.sh"`
- PreToolUse `Write|Edit|NotebookEdit`:
  `bash "${CLAUDE_PROJECT_DIR}/plugin-dev/dogfood.sh" pre-tool`
- SessionStart:
  `bash "${CLAUDE_PROJECT_DIR}/plugin-dev/dogfood.sh" session-start`

Hooks run unsandboxed. The Claude Code command sandbox protects
`.claude/settings.json`, `.claude/hooks` and `.claude/skills` from writes, but
`<consumer>/plugin-dev/` sits under the writable project root. A sandboxed Bash
command can overwrite either script, and the next Write/Edit or session start
runs the new content outside the sandbox. The hook definitions are protected;
their targets are not.

## What edify did locally

Added `"sandbox": {"filesystem": {"denyWrite": ["./plugin-dev"]}}` to its
`.claude/settings.json`; a sandboxed write under `plugin-dev/` then fails with
`Read-only file system`. That holds only for one consumer and has to be repeated
by each; `just update-plugin-dev` now has to run unsandboxed there.

## Proposal

Fix it in the toolkit so every consumer gets it: either have `install.sh` add
the `denyWrite` entry for `plugin-dev/` when it writes the hooks, or install the
hook entry points under `.claude/hooks/` (already write-denied) so they no
longer execute from a writable path. Also check whether `version-guard.sh`'s
`git` call can be steered through a sandbox-writable `.git/config`; that was not
verified.
