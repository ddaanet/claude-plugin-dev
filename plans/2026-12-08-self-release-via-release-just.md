# Plan: this repo releases itself through `release.just`

2026-12-08. The second TODO item, moved ahead of the hooks-plugin release
(`plans/2026-12-08-hooks-plugin.md`, Decided 3) so 0.21.0 is the first release
`plugin-dev/release.just` cuts here and `bump_marketplace` maintains the
`plugin-rig` marketplace entry. `scripts/self-release.sh` retires with it.
Sequenced after the hooks plan's Task 1, which adds the manifest this plan
releases from.

## Why

This repo releases the toolkit with a script of its own that duplicates the
shipped pipeline's shape (probe every step, `--resume`) without its marketplace
step. Once `plugin-dev/` is a plugin with a marketplace entry, the shipped
pipeline is the one that knows how to publish it; keeping two leaves the
marketplace to hand edits and two release flows to maintain.

## Decided with my human partner

1. **An opt-in plugin root.** The shipped scripts read
   `.claude-plugin/plugin.json` at the repo root (`release.sh:46`). A setting,
   `PLUGIN_DEV_PLUGIN_ROOT` (a path relative to the repo root, default `.`),
   names the plugin's directory instead; this repo's root justfile exports it as
   `plugin-dev`, beside `PLUGIN_DEV_SOURCE`. Never discovered by search: a
   consumer's vendored `plugin-dev/.claude-plugin/plugin.json` stays inert. A
   root manifest was ruled out: it would make this repo's root look like a
   plugin to version-guard, dogfood and `plugin-rig`'s own hooks.
2. **The dist tree is re-rooted at the plugin root.** With the setting, the tree
   `dist.sh` builds holds the plugin root's contents at its root, so consumers
   vendor `plugin-dev/`'s files, not `plugin-dev/plugin-dev/`, and `dist.sh`'s
   root-manifest check holds. `dogfood.sh sync` follows the same rule. Origin's
   `dist` branch is created at `dist-v0.20.0` before the first run, so dist
   history continues the split-tag lineage instead of starting a root commit
   beside it. The marketplace entry takes `ref: "dist"`, as its siblings do.
3. **`plugin-dev/VERSION` retires in this change.** `release.sh` bumps JSON
   only. `update.sh` and the root `outdated-consumers` recipe read the version
   from `plugin-dev/.claude-plugin/plugin.json`, falling back to `VERSION` for
   copies vendored before 0.21.0. The update that brings 0.21.0 in runs the
   consumer's old `update.sh`, which already falls back to the tag name's
   version when `VERSION` is missing (`update.sh:142-145`). This supersedes the
   hooks plan's "bumped with `plugin-dev/VERSION` until retired separately".

Accepted: in this repo version-guard does not guard
`plugin-dev/.claude-plugin/plugin.json`, as hooks run without the justfile's
export and the project root has no manifest. The release owns the field and its
drift check catches a hand edit.

## Contract

- With `PLUGIN_DEV_PLUGIN_ROOT` unset or `.`, every shipped script behaves
  byte-for-byte as today; existing suites pass unedited.
- With it set to `sub`, `release.sh`, `check-version.sh`,
  `release-manifests.sh`, `release-marketplace.sh`, `dist.sh` and
  `dogfood.sh sync` read `sub/.claude-plugin/plugin.json` as the manifest;
  `release.manifests` and `dist.include` are read from where today's root copies
  sit, and what their paths are relative to is stated in
  `docs/references/release-manifests.md` and `dist-branch.md`. A set value
  naming no directory with a manifest refuses in preflight with the setting's
  name in the message.
- `check-version.sh` takes the manifest and marketplace paths from its caller;
  `release-tags.sh:154` passes them, so the two can no longer resolve different
  manifests.
- A new marketplace entry for a re-rooted dist is the sibling url shape with
  `ref: "dist"`; an existing entry has `.version` and `.source.ref` bumped as
  today.
- `update.sh` reports and checks the version from the vendored manifest, from
  `VERSION` when the manifest has none; `tests/update-plugin-dev-test.sh` covers
  both, the fallback with a pre-0.21.0 fixture.
- In this repo, `just release` with `MARKETPLACE_DIR` from `.envrc` bumps the
  manifest, commits, tags `vX.Y.Z`, pushes `dist` and `dist-vX.Y.Z` with
  `plugin-dev/`'s contents at the root, bumps the `plugin-rig` entry, and
  creates the GitHub release; `just resume-release` finishes a partial one.

## Tasks

One commit each, reviewed as it lands, red test first for each behaviour change.
1 and 2 are independent; 3 follows 1; 4 follows 1 to 3; 5 follows 4.

1. **Plugin root setting.** Thread `PLUGIN_DEV_PLUGIN_ROOT` through
   `release.sh`, `release-preflight.sh`, `release-manifests.sh`,
   `release-marketplace.sh` and `release-tags.sh`; `check-version.sh` gains
   explicit path arguments. Suites: `check-version-test.sh` and the release
   suites gain a subdirectory-plugin fixture.
2. **`VERSION` reader.** `update.sh` and the root justfile's
   `outdated-consumers` read the manifest's version with the `VERSION` fallback.
   `update-plugin-dev-test.sh` gains both fixtures.
3. **Re-rooted dist.** `dist.sh` (tree, validate, commit) and `dogfood.sh sync`
   honour the setting; the `dist-*`, `release-dist-*` and `dogfood-sync-*`
   suites gain a subdirectory fixture. Settle here what this repo's
   `dist.include` holds, from `dist.sh`'s grammar, so it does not become a
   second copy of `tests/dist-tree-test.sh`'s list.
4. **This repo switches over.** Root `justfile`: export the setting, import
   `plugin-dev/release.just`, drop its own `release` and `resume-release`, and
   decide what the imported `update-plugin-dev` and `dogfood` recipes do here
   (they make no sense in the source tree: shadowing them is not possible in
   just, so state the outcome of running each). Add `dist.include` and
   `MARKETPLACE_DIR` to `.envrc`. Delete `plugin-dev/VERSION`,
   `scripts/self-release*.sh`, `tests/self-release-*-test.sh` and
   `docs/references/self-release.md`, with every inbound reference
   (`craft:removing-cleanly`); `tests/dist-tree-test.sh` and the install suites'
   `VERSION` fixtures follow.
5. **Docs.** design.md's self-release decisions (around :258-273) and
   distribution.md's VERSION section (:301-326) rewritten for the plugin root
   and the manifest version; CLAUDE.md's "Releasing the toolkit" section and its
   two non-goals ("no `.claude-plugin/plugin.json` here", "don't run
   `release.just`'s recipes from this repo"); README.md:208-232;
   `docs/toolkit-layout.md`; the `release-flow`, `release-manifests`,
   `dist-branch` and `distribution` references. Dispatched.

Then, outside the commits: push origin's `dist` branch at `dist-v0.20.0` (with
my human partner's go-ahead, as it publishes a ref), and the hooks plan's
remaining tasks before the 0.21.0 release.

## Not verified

A `git subtree pull --squash` across the dist lineage is untested; seeding
`dist` at `dist-v0.20.0` makes it the same lineage, so the question does not
arise. Task 4 states what running `just update-plugin-dev` in this repo does
rather than assuming it fails safely.
