## Remaining

- Write the task list for the dist build step into
  `plans/2026-12-02-dist-build-step.md`, as contracts.
- Implement the build step in `dist.sh`, `dogfood.sh`, `check-refs.sh` and
  `push_dist`, with tests, the doc updates the design lists and a migration note
  marked breaking.
- Release the toolkit through `edify:release`; handoff's Codex port waits on the
  dist tag.
- After the release, propose a note for handoff's `inbox/`: `sync-checkpoint`
  cannot become `build` unchanged, because it finds its targets by globbing the
  committed copies, and its `dist.include` does not list `agent-plugin`.
