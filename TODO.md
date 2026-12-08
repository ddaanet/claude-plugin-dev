## Remaining

- Ship the toolkit's hooks as a Claude Code plugin rooted at `plugin-dev/` (the
  dist tag is both the vendored subtree and the plugin): version-guard and the
  two dogfood hooks move to `hooks/hooks.json`, the dogfood hooks root at
  `CLAUDE_PROJECT_DIR` behind the manifest check, install.sh stops touching
  `.claude/settings.json` and its `./plugin-dev` denyWrite entry goes. Breaking:
  migration note, marketplace entry proposed to claude-plugins, design.md "one
  install.sh wires everything" retired. Write the plan in `plans/` before
  starting. The standalone 0.20.1 is dropped; this release carries
  5542c15..ad2ad02.
- After the plugin release, make this repo release itself through
  `plugin-dev/release.just`, retiring scripts/self-release.sh: needs
  `release.sh` to bump the plain-text `VERSION` and to cut a dist tag with the
  subtree at its root.
- Once the plugin release is tagged, move the 14 consumers under
  /Users/david/code (every sibling with `plugin-dev/VERSION`) to its dist tag
  with `just update-plugin-dev dist-vX.Y.Z`, run unsandboxed, then apply its
  migration note. Stash edify's and gitlore's tracked edits around it. Run each
  gate as `env -u VIRTUAL_ENV PATH=<repo>/.venv/bin:$PATH just precommit`.
  cwd-safety, candidature, prohibitions and ghmem fail check-size on files
  predating the update.
