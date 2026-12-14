## Remaining

- `dogfood.sh pre-tool` tells the agent the source of `dist/plugin/X` is
  `<root>/X`, which is `<root>/plugin-dev/X` with `PLUGIN_DEV_PLUGIN_ROOT` set,
  and hooks do not receive the justfile's export. Trigger: the first dogfood run
  in a subdirectory-plugin repo, or before the setting is documented for
  third-party consumers.
