## Current task

Add the dist build step designed in `plans/2026-12-02-dist-build-step.md`: a
plugin's `build` recipe runs in a temporary copy of plain files, and its output
ships on `dist`. My human partner settled the four decisions listed there and
said to go on to the implementation. Tasks 1 to 3 of the plan are committed and
reviewed; task 3's review fixes land right after it.

First action: task 4 of the plan's "Tasks". My human partner agreed that the
release commit is built and validated before anything is pushed.
