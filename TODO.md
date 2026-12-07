## Remaining

- Review the 6 files in Claude Code's default memory directory,
  /Users/david/.claude/projects/-Users-david-code-claude-plugin-dev/memory,
  against gitlore:memory-writing: write those that pass into the memory store,
  then propose removals and remove only what my human partner agrees to.
  Trigger: the strict-validate brief is triaged.
- When a machine with bash 3.2 is at hand, run
  `tests/dogfood-sync-build-test.sh` there with that bash first on PATH: the
  status test after the subshell in `dist_source_excludes` was only emulated.
