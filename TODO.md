## Remaining

- Task 5 of the plan, the build in `check-refs.sh`, with the copy function of
  task 4.
- Task 6 of the plan, the migration note marked breaking. It also says that a
  plugin with a `dist.include` and a justfile that does not parse is now
  refused.
- Review each task's commit as it lands, through `edify:review`, before the next
  task starts.
- Release the toolkit through `edify:release`; handoff's Codex port waits on the
  dist tag.
- After the release, propose a note for handoff's `inbox/`: `sync-checkpoint`
  cannot become `build` unchanged, because it finds its targets by globbing the
  committed copies, and its `dist.include` does not list `agent-plugin`.
