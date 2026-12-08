## Current task

The toolkit's hooks move into a project-scoped plugin named `plugin-rig`, rooted
at `plugin-dev/`, and this repo switches to releasing through the shipped
`release.just`. Both plans are written and agreed:
`plans/2026-12-08-hooks-plugin.md` and
`plans/2026-12-08-self-release-via-release-just.md`; the order is hooks Task 1,
then the self-release plan, then the rest of the hooks plan, then the 0.21.0
release. First action: execute the hooks plan's Task 1 (plugin skeleton:
`plugin-dev/.claude-plugin/plugin.json` named plugin-rig at version 0.20.0,
`plugin-dev/hooks/hooks.json`, dist-tree list, new hooks-json suite, CLAUDE.md
non-goal rewrite, live `--plugin-dir` check), then its per-commit review.
