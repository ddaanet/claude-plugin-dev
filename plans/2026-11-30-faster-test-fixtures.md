# Faster test fixtures — evidence

Prospective work, after the 0.18.0 release: cut the wall time of
`just precommit`, slowest suites first (my human partner's call, 2026-11-30).

## Measurement

Each `tests/*-test.sh` run alone, in sequence, on 2026-11-30 at dedaacf, while
two release reviews ran beside it, so absolute times are inflated; the ranking
is what this records. 78 suites, all green, 831 s summed. `precommit` runs them
one after another (`justfile`, the `for t in tests/*-test.sh` loop), so the sum
is the gate's wall time.

| Suite | s |
| --- | --- |
| release-core-root-skip | 52.6 |
| release-manifests | 39.6 |
| release-dist-resume | 37.7 |
| update-plugin-dev-memory | 31.1 |
| release-dist-optin | 29.9 |
| release-core | 28.7 |
| self-release-branch | 27.5 |
| release-dist-publish | 25.3 |
| release-manifests-bump | 25.2 |
| release-tree | 23.6 |
| release-branch | 22.6 |
| release-dist-refusal | 21.0 |
| release-handoff | 20.2 |

Every other suite is under 20 s.

## Known levers

- Per-scenario fixtures rebuilt from scratch: each `new_sandbox` makes bare
  origins, seed repos and a toolkit split (about 15–30 git processes). Build one
  pristine fixture per suite and `cp -a` it per scenario, rewriting the origin
  URL (or using relative remote paths).
- The gate runs suites serially on a 4-vCPU box. Running them in parallel is a
  larger lever than any fixture change, but it changes the gate's shape and
  output: a design question to raise before the fixture work, not folded into
  it.

Re-measure on an idle machine before starting.
