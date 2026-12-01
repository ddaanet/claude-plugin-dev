# Faster test fixtures — evidence

Prospective work, after the 0.18.0 release: cut the wall time of
`just precommit`, slowest suites first (my human partner's call, 2026-11-30).

## Measurement

Each `tests/*-test.sh` run alone, in sequence, on 2026-12-01 at 8f1ae05, on an
8-vCPU, 16 GB box with load around 4 from idle sessions. 78 suites, all green,
326.5 s wall. `precommit` runs them one after another (`justfile`, the
`for t in tests/*-test.sh` loop), so that is the gate's wall time. The longest
suite, 15.4 s, is the floor a parallel run cannot go under.

| Suite | s |
| --- | --- |
| release-core-root-skip | 15.4 |
| update-plugin-dev-memory | 15.1 |
| release-manifests | 14.4 |
| self-release-branch | 13.1 |
| release-manifests-bump | 12.5 |
| release-tree | 11.5 |
| self-release-publish | 11.1 |
| release-core | 10.0 |
| self-release-refusal | 8.9 |
| release-dist-publish | 8.5 |
| release-dist-optin | 8.2 |
| release-push-route | 8.1 |

Every other suite is under 8 s; 49 are under 5 s.

## Parallel suites

Done: `scripts/run-suites.sh` runs them eight at a time. The full
`PLUGIN_DEV_GATE_FORCE=1 just precommit` went from about 340 s to 75 s wall (2 m
45 s user, 3 m 11 s sys: process spawning, not the tests' own work, dominates).
Fixture work now cuts total CPU, which shortens the parallel wall time roughly
in proportion.

## Known levers

- Per-scenario fixtures rebuilt from scratch: each `new_sandbox` makes bare
  origins, seed repos and a toolkit split (about 15–30 git processes). Build one
  pristine fixture per suite and `cp -a` it per scenario, rewriting the origin
  URL (or using relative remote paths).
- The gate runs suites serially on an 8-vCPU box. Running them in parallel is a
  larger lever than any fixture change, but it changes the gate's shape and
  output: a design question to raise before the fixture work, not folded into
  it.
