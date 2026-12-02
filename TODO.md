## Open decisions

- Dist build step: what happens when a rebuild differs from the first build,
  since `just resume-release` must reproduce the same dist commit (refuse, or
  avoid rebuilding).
- Dist build step: how a plugin declares it. The brief sketches a `dist.build`
  file at the root naming a command such as a `just` recipe.

## Remaining

- Settle the rest of the dist build step design from
  `inbox/2026-12-01-dist-build-step.md`: building from the release commit and
  not the worktree, `just dogfood` running the same step, and `check-refs` and
  `claude plugin validate --strict` seeing the built tree.
- Write the agreed design into `plans/` and delete the inbox brief.
- Implement the dist build step from that design, then release the toolkit
  through `edify:release`; handoff's Codex port waits on the dist tag.
