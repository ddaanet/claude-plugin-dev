## Remaining

- Ship the toolkit's hooks as the project-scoped `plugin-rig` plugin rooted at
  `plugin-dev/`: execute `plans/2026-12-08-hooks-plugin.md`, Tasks 2 to 6 (Task
  1 landed); its Tasks 2 and 3 follow the self-release plan's Tasks 1 to 4.
  Breaking release 0.21.0, carrying 5542c15..ad2ad02; the standalone 0.20.1 is
  dropped.
- Make this repo release itself through `plugin-dev/release.just`, retiring
  `scripts/self-release.sh` and `plugin-dev/VERSION`: execute
  `plans/2026-12-08-self-release-via-release-just.md` after the hooks plan's
  Task 1 and before the 0.21.0 release, which is its first run.
- Once the plugin release is tagged, move the 14 consumers under
  /Users/david/code (every sibling with `plugin-dev/VERSION`) to its dist tag
  with `just update-plugin-dev dist-vX.Y.Z`, run unsandboxed, then apply its
  migration note. Stash edify's and gitlore's tracked edits around it. Run each
  gate as `env -u VIRTUAL_ENV PATH=<repo>/.venv/bin:$PATH just precommit`.
  cwd-safety, candidature, prohibitions and ghmem fail check-size on files
  predating the update.
