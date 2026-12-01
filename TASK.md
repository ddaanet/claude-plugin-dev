## Current task

Cut `just precommit`'s wall time. Suites now run eight at a time through
`scripts/run-suites.sh` (75 s, down from about 340 s on the 8-vCPU box). Next
lever: per-suite shared fixtures in the slowest suites, evidence in
`plans/2026-11-30-faster-test-fixtures.md`, pending my human partner's call on
whether 75 s is worth further work.
