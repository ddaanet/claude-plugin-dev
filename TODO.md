## Remaining

- Task 4 of `plans/2026-12-02-dist-build-step.md`, the build in `just dogfood`.
  Settled beyond the plan: the shared copy function in `toolkit/dist-build.sh`
  uses `list_ignored` and rsync, includes submodule files, and unsets git's
  repository-local variables for its listings only, not in the calling shell.
  `list_ignored` takes the caller's `dist_prefix`, and what `just dogfood`
  prints today does not change. `dist_has_build` runs in the plugin's root, only
  with a `dist.include`, before any copy. `filter_rules` tells file from
  directory in the tree being synced. Every refusal comes before `dist/plugin/`
  is created or touched, and the two hooks still do not load `dist-build.sh`.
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
