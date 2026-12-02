## Current task

Add the dist build step designed in `plans/2026-12-02-dist-build-step.md`: a
plugin's `build` recipe runs in a temporary copy of plain files, and its output
ships on `dist`. My human partner settled the four decisions listed there and
said to go on to the implementation; no code is written yet.

First action: run the per-commit review (`edify:review`) on the commit that
added that design file, since it is a content commit and has not been reviewed.
