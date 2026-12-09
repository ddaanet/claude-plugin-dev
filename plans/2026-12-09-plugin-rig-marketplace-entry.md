# Draft: the `plugin-rig` marketplace entry

Task 6 of `plans/2026-12-08-hooks-plugin.md`. Nothing is written into
`/Users/david/code/claude-plugins` until my human partner approves the write.

`bump_marketplace` (`plugin-dev/release-marketplace.sh`) adds this entry itself
on the first `just release`, from `plugin-dev/.claude-plugin/plugin.json`, the
`origin` remote and `dist.include`'s presence. The draft below is what it
produces for 0.21.0, so a hand-written entry is only needed to install the
plugin before that release. It then must carry the same shape, because the
release bumps `.version` and `.source.ref` on an existing entry and leaves the
rest.

```json
{
  "name": "plugin-rig",
  "source": {
    "source": "url",
    "url": "https://github.com/ddaanet/claude-plugin-dev.git",
    "ref": "dist"
  },
  "description": "Hooks for Claude Code plugin repositories that vendor the claude-plugin-dev toolkit: the plugin.json version guard and the dogfood hooks.",
  "version": "0.21.0",
  "author": { "name": "David Allouche" },
  "repository": "https://github.com/ddaanet/claude-plugin-dev",
  "license": "MIT"
}
```

Writing it before the release would point `ref: "dist"` at a branch origin does
not have yet (it is created at `dist-v0.20.0`, then advanced by the release), so
the entry is best left to the release.
