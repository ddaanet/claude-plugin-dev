## Current task

The toolkit's hooks are moving into a Claude Code plugin rooted at
`plugin-dev/`, replacing install.sh's `.claude/settings.json` wiring; TODO.md
holds the steps and the settled decisions. The rename `toolkit/` to
`plugin-dev/` has landed and been reviewed, with the `PLUGIN_DEV_SOURCE` marker
the root justfile exports keeping this repo's shipped tree in check-size and
check-refs scope. First action: write the plugin plan in `plans/` (hooks.json
for version-guard and the two dogfood hooks, dogfood hooks rooted at
`CLAUDE_PROJECT_DIR` behind the manifest check, install.sh's settings half
removed, migration note, marketplace entry proposal) and show it to my human
partner before any code.
