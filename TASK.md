## Current task

Design a plugin-owned build step for the dist build, requested by the handoff
plugin in `inbox/2026-12-01-dist-build-step.md`: `dist.sh` ships only files
already in the release commit, so handoff has to commit generated copies of its
shared modules, and its Codex port waits on this. My human partner approved
starting the design; nothing is designed or written yet, and the brief's
`dist.build` sketch is input, not a decision. The `precommit` speed-up is
finished and its remaining fixture work was declined.

First action: read the brief, then `docs/references/dist-branch.md` and
`toolkit/dist.sh`, and open the design with my human partner on one question,
problem first: what should happen when a build gives different output the second
time, given that `just resume-release` has to rebuild the same dist commit.
