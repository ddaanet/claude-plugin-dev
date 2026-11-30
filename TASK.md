## Current task

Release the toolkit as 0.18.0 through `edify:release`: `dev` carries the
extra-manifests feature (6122c62, f00a571) and the sandbox denyWrite change for
`./plugin-dev` (3a92417, with review fixes 2a8d8f6, dc936cf and refactor
da78517). Each of those commits had its per-commit medium review, but none of
the release's own steps (simplify, the Fable and Codex release reviews over
`main...dev`) has run. The migration note `toolkit/migrations/v0.18.0.md` is
already written, not marked breaking. First action: load `edify:release` and
start at its step 1.
