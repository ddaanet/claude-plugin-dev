## Current task

Implementing `plans/2026-11-28-release-extra-manifests.md` (from the handoff
plugin's brief, promoted to
`plans/2026-11-27-brief-release-extra-manifests.md`): `release` writes the
bumped version into every manifest a root `release.manifests` file lists, in the
one release commit, with one equality check before any side effect and a refusal
on resume. My human partner approved the plan and its defaults; the size
handling (new `toolkit/release-manifests.sh`, split `release-publish.sh` only if
the edit crosses 20000 bytes) is the plan's choice, offered for confirmation and
not answered. First action: load `edify:dispatch`, then dispatch step 1, the red
suites `tests/release-manifests-test.sh` and
`tests/release-manifests-bump-test.sh`.
