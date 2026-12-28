# `marketplace add ddaanet/plugins` fails where the older name is registered

From a plugin-craft session, 2026-12-21.

A machine that registered the `ddaanet` marketplace from
`ddaanet/claude-plugins`, the older name of the same repository, cannot run the
command the toolkit gives:

```
claude plugin marketplace add ddaanet/plugins
```

It exits 1 with "its source doesn't match its extraKnownMarketplaces entry". The
marketplace is already usable there: the plugin install that follows succeeds
without the add. A user who stops at the error, or chains the two commands with
`&&`, never reaches the install.

Reproduced on Claude Code 2.1.353 in an isolated config, by the validator run
during the plugin-craft 0.3.0 release. Not run again for this note.

The command appears in:

- `README.md:138`
- `plugin-dev/README.md:173`
- `plugin-dev/install.sh:181` (printed as a next step)
