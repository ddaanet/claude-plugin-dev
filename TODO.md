## Remaining

- After the 0.21.0 release is tagged, move the 14 consumers under
  /Users/david/code (every sibling with `plugin-dev/VERSION`, now also
  `plugin-dev/.claude-plugin/plugin.json`) to its dist tag with
  `just update-plugin-dev dist-vX.Y.Z`, run unsandboxed, then apply
  `plugin-dev/migrations/v0.21.0.md` for the steps. Stash edify's and gitlore's
  tracked edits around it. Run each gate as
  `env -u VIRTUAL_ENV PATH=<repo>/.venv/bin:$PATH just precommit`. cwd-safety,
  candidature, prohibitions and ghmem fail check-size on files predating the
  update. Trigger: the release is tagged and pushed.
- `check-version.sh` run bare (`just check-version`) ignores
  `PLUGIN_DEV_PLUGIN_ROOT`: its default manifest is the vendored layout's, so in
  this repo it fails in `jq` on a missing root `.claude-plugin/plugin.json`.
  Default it to `$PLUGIN_DEV_PLUGIN_ROOT/.claude-plugin/plugin.json` under the
  repo root, with a `check-version-test.sh` scenario. Found running Task 4 of
  `plans/2026-12-08-self-release-via-release-just.md`.
- `check-refs.sh` without `--shipped` (`just check-refs`) reads the shipped set
  from `dist.sh paths`, whose paths are relative to `PLUGIN_DEV_PLUGIN_ROOT`,
  but matches them against the repo root: in this repo the root `README.md` and
  `LICENSE` read as shipped and it refuses three links. Prefix the plugin root,
  with a `check-refs-shipped-test.sh` scenario. The gate passes
  `--shipped plugin-dev` and is unaffected. Found in the same Task 4.
- `dogfood.sh pre-tool` tells the agent the source of `dist/plugin/X` is
  `<root>/X`, which is `<root>/plugin-dev/X` with `PLUGIN_DEV_PLUGIN_ROOT` set,
  and hooks do not receive the justfile's export. Trigger: the first dogfood run
  in a subdirectory-plugin repo, or before the setting is documented for
  third-party consumers.
