## Open decisions

- Split `toolkit/release-publish.sh` unconditionally before the feature, or only
  if the drafted edit takes it past 20000 bytes (plan step 3, the plan's
  default)? My human partner approved "split first" at triage; the plan put the
  new code in `toolkit/release-manifests.sh` instead.

## Remaining

- Plan step 2: red review by a different agent, each scenario failing on an
  assertion against the unchanged tree.
- Plan step 3: measure `release-publish.sh` with the green edit drafted; over
  the cap, land the `release-dist.sh` move as its own commit first.
- Plan step 4: green — `release-manifests.sh`, the `release.sh` calls,
  `bump_commit_tag`/`rollback_bump`, shipped-file lists.
- Plan step 5: docs — `docs/references/release-flow.md` section,
  `docs/design.md` hub line, `toolkit/README.md` (or a `toolkit/manual/` page),
  `docs/toolkit-layout.md`.
- Plan step 6: `just precommit`, one commit, `/code-review medium` via
  `edify:review`; once a dist tag ships it, a note in `~/code/handoff/inbox/`
  naming it.
