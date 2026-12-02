## Current task

Add the dist build step designed in `plans/2026-12-02-dist-build-step.md`: a
plugin's `build` recipe runs in a temporary copy of plain files, and its output
ships on `dist`. My human partner settled the four decisions listed there and
said to go on to the implementation. The design is reviewed and corrected, and
`list_ignored` is in `toolkit/dist-build.sh`; the feature itself is not started.

First action: get my human partner's answer on decision 1, then write the task
list. The question: should a release run its second build and validation after
the release commit but before anything is pushed, so that a build that breaks on
the new version leaves nothing public? Proposed default: yes.
