## Remaining

- When a machine with bash 3.2 is at hand, run
  `tests/dogfood-sync-build-test.sh` there with that bash first on PATH: the
  status test after the subshell in `dist_source_excludes` was only emulated.
- Once the toolkit release carrying the install.sh re-run fix (5542c15..1ff03a5)
  is tagged, move the 14 consumers under /Users/david/code (every sibling with
  `plugin-dev/VERSION`) to its dist tag with
  `just update-plugin-dev dist-vX.Y.Z`, run unsandboxed. Stash edify's and
  gitlore's tracked edits around it. Run each gate as
  `env -u VIRTUAL_ENV PATH=<repo>/.venv/bin:$PATH just precommit`: this
  session's VIRTUAL_ENV otherwise leaks into ty and pytest. cwd-safety,
  candidature, prohibitions and ghmem fail check-size on files predating the
  update.
