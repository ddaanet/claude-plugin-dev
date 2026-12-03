## Remaining

- Release the toolkit through `edify:release`; handoff's Codex port waits on the
  dist tag.
- After the release, propose a note for handoff's `inbox/`: `sync-checkpoint`
  cannot become `build` unchanged, because it finds its targets by globbing the
  committed copies, and its `dist.include` does not list `agent-plugin`.
