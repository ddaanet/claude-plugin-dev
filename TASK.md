## Current task

`plans/2026-11-28-release-extra-manifests.md` is implemented on `dev` (feature
`6122c62`, review fix `ba73b2f`, both reviewed medium; only lows remain).
`release-publish.sh` stayed under the cap, so no split; my human partner
confirmed no unconditional split.

## Remaining

- Once a toolkit dist tag ships the feature (trigger: the next `just release`),
  drop a note in `~/code/handoff/inbox/` naming that dist tag; the consumer's
  side is theirs.
