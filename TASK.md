## Current task

Implementing `plans/2026-11-30-sandbox-deny-vendored-tree.md`: `install.sh` adds
`./plugin-dev` to the consumer's `.sandbox.filesystem.denyWrite`, so a sandboxed
command cannot rewrite the hook scripts that run unsandboxed. The probe (step 1,
`plans/2026-11-30-sandbox-deny-vendored-tree/reports/probe.md`) showed Claude
Code already refuses sandboxed writes into the loaded dogfood copy, so
`./dist/plugin` gets no entry. My human partner approved the plan. First action:
load `edify:dispatch`, then dispatch plan step 2, the red suite
`tests/install-sandbox-test.sh` (Sonnet), with the fixture taken from
`tests/install-settings-test.sh`.
