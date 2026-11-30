## Remaining

- Plan step 2: red review of `tests/install-sandbox-test.sh` by a different
  agent; each case fails on an assertion against the unchanged `install.sh`.
- Plan step 3: green (Haiku), `install.sh` adds the entry in the hooks' jq
  pipeline.
- Plan step 4: docs per the plan, including the migration note and the `!`
  instruction for `update-plugin-dev` in both READMEs.
- Plan step 5: `just precommit`, one commit, `/code-review medium` via
  `edify:review`.
- Toolkit release via `edify:release` (`dev` carries the extra-manifests feature
  and this change).
- After the dist tag ships: notes in `~/code/handoff/inbox/` (extra manifests)
  and `~/code/edify/inbox/` (sandbox deny) naming the tag.
