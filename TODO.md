## Remaining

- Toolkit release 0.18.0 via `edify:release` over `main...dev`.
- After the dist tag ships: a note in `~/code/handoff/inbox/` (extra manifests)
  and one in `~/code/edify/inbox/` (sandbox deny for `./plugin-dev`), each
  naming the tag.
- After the 0.18.0 dist tag ships: optimize `just precommit`, which takes too
  long (78 suites run serially, about 830 s under load). Running the suites in
  parallel first, then fixtures of the slowest suites. Evidence and levers in
  `plans/2026-11-30-faster-test-fixtures.md`.
