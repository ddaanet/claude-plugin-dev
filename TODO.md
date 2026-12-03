## Remaining

- Release the toolkit as 0.19.0 through `edify:release`, with a minor bump to
  match `toolkit/migrations/v0.19.0.md`; handoff's Codex port waits on the dist
  tag.
- After the release, propose a note for handoff's `inbox/`: `sync-checkpoint`
  cannot become `build` unchanged, because it finds its targets by globbing the
  committed copies, and its `dist.include` does not list `agent-plugin`.
- When a machine with bash 3.2 is at hand, run
  `tests/dogfood-sync-build-test.sh` there with that bash first on PATH: the
  status test after the subshell in `dist_source_excludes` was only emulated.
