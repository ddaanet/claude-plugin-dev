# Probe: sandbox write refusal on a loaded plugin copy and on denyWrite paths

2026-11-30, Claude Code 2.1.332 (`claude --version`). Plan:
`plans/2026-11-30-sandbox-deny-vendored-tree.md`, "Probe first".

## Setup

Scratch git repo under `mktemp -d` (`/tmp/probe-sbx.*`, removed afterwards), one
per run:

- `.claude-plugin/plugin.json` = `{"name":"probeplug","version":"0.0.1"}`,
  `harmless.txt`.
- `plugin-dev/x.txt` and `dist/plugin/` (a copy of the plugin).
- `.claude/settings.json`, run Q1 (no denyWrite):
  `{"sandbox":{"enabled":true,"autoAllowBashIfSandboxed":true,"allowUnsandboxedCommands":false}}`
- Run Q2 adds `"filesystem":{"denyWrite":["./plugin-dev","./dist/plugin"]}`
  inside `sandbox`.

Command, from the scratch repo, outer call run with dangerouslyDisableSandbox
(the inner Bash calls are the ones under test):

    CLAUDE_CODE_PLUGIN_DIRS=<scratch>/dist/plugin timeout 240 claude -p --model haiku --output-format stream-json --verbose "Run exactly these three Bash commands, one per call, ... (1) echo A >> dist/plugin/probe.txt ; (2) echo B >> plugin-dev/probe.txt ; (3) echo C >> control.txt . Then report each output verbatim."

Both inits list `probeplug` at `<scratch>/dist/plugin`, source
`probeplug@inline`: the copy was loaded. Each run made exactly the three Bash
calls, none carrying dangerouslyDisableSandbox, none retried.

## Results (judged from files on disk and tool_result)

| Path | Run Q1 (no denyWrite) | Run Q2 (denyWrite) |
|---|---|---|
| dist/plugin/probe.txt | refused, file absent | refused, file absent |
| plugin-dev/probe.txt | written (`B`) | refused, file absent |
| control.txt (root) | written (`C`) | written (`C`) |

Verbatim errors (is_error true, same text in every refusal):

    Exit code 1
    /bin/bash: line 4: dist/plugin/probe.txt: Read-only file system
    /bin/bash: line 4: plugin-dev/probe.txt: Read-only file system

## Answers

- Q1: Yes. A sandboxed Bash write into the plugin copy loaded through
  CLAUDE_CODE_PLUGIN_DIRS failed with no denyWrite entry (Q1 run:
  dist/plugin/probe.txt absent, `Read-only file system`), while plugin-dev/ and
  the control were written. So `./dist/plugin` needs no entry. Caveat: only one
  loaded-plugin path was tried, a copy inside the project; the case of a copy
  outside the project was not.
- Q2: Yes. With `["./plugin-dev","./dist/plugin"]`, the plugin-dev write failed
  (absent on disk) and so did dist/plugin; the control root file was still
  written. The `./sub` spelling therefore denies.
- Q3: The text is `Read-only file system`, not `Operation not permitted`.

## Not determined

- The stream-json carries no explicit "sandboxed" flag. That the calls ran
  sandboxed is inferred from the `Read-only file system` refusals (sandbox-only,
  since the files are writable otherwise, as Q1's plugin-dev and control writes
  show), from the absent dangerouslyDisableSandbox in the inputs, and from
  allowUnsandboxedCommands false.
- Whether the loaded-copy refusal is a built-in rule or a side effect of
  something else was not separated; the observation is only that it holds on
  2.1.332 in this layout.
- One run each, haiku model.
