## Current task

Add the dist build step of `plans/2026-12-02-dist-build-step.md`: a plugin's
`build` recipe runs in a temporary copy, and its output ships on `dist`. My
human partner settled its decisions, including that the release commit is built
and validated before anything is pushed. Tasks 1 to 3 are implemented and their
review loops closed.

Task 4, the build in `just dogfood`, was stopped just after it began. Its only
trace is `tests/dogfood-sync-build-test.sh`, an unfinished and unreviewed suite
written before any of the code it tests, so `just precommit` is expected to fail
while it is there.

First action: dispatch task 4 to a fresh agent, with the points settled for it
in `TODO.md`, telling it to finish or rewrite that suite.
