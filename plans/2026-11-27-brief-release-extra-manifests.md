## Brief: `release` bumps the consumer's extra manifests in its own bump commit

2026-11-27 — from the autodrive-handoff plugin repo (`~/code/handoff`, vendors
`plugin-dev/` at `dist-v0.17.1`)

### Decisions

- The toolkit's release flow gains a way for a consumer to name extra JSON
  manifests whose `.version` must move with `.claude-plugin/plugin.json`.
  `bump_commit_tag` (`toolkit/release-publish.sh`) writes the same computed `$V`
  into each of them and stages them in the one bump commit it tags.
- The aim is that a tag can never carry manifests at different versions. With
  this in place, the consumer drops its hand-made pre-release bump commit and
  tightens its own coupling check to strict equality.
- Where the list is declared is for you to decide. A justfile variable read by
  `release.just` and passed to `release.sh` (an env var or an argument) fits the
  existing `dist.include` pattern, but that is a suggestion, not a ruling.

### Constraints

- Opt-in, and a no-op when the list is empty: every other consumer's release
  must behave exactly as it does now.
- Each listed path is relative to the plugin root and must be an existing file
  with a non-empty string `.version`. Refuse in preflight, before any side
  effect, rather than partway through the release.
- First release (`first_release=1`, which tags HEAD with no commit): each extra
  manifest must already equal the main manifest's version. Refuse otherwise,
  naming both.
- Preflight should refuse when an extra manifest's version differs from the main
  manifest's before the bump, since they are meant to be equal between releases.
- Resume (`release-resume.sh`): a partial release is judged against the tag and
  the main manifest. An extra manifest at a different version than the tag is a
  partial state the resume must either report or finish. Decide which, and test
  it.
- Writes go through `jq`, not a regex, as the main manifest's write already
  does. Paths may contain spaces; quote them and pass them as a list (bash 3.2:
  no `mapfile`).
- `version-guard.sh` keeps guarding only the main manifest. The consumer's
  agents edit the extra manifests only through the release.

### Rejected approaches

- A consumer-side wrapper recipe that bumps the extra manifest, commits, then
  calls `just release <tier>`. A direct `just release` bypasses it, and that
  path still tags the extra manifest one release behind: `prerelease` passes
  because the manifests are equal before the bump.
- A consumer `prerelease` step that does the bump. `release` calls it with no
  arguments, so it never sees the tier.
- Keeping the consumer's current scheme: the Vibe manifest is bumped one tier
  ahead by hand before the release, and the gate accepts "equal or one bump
  ahead". It tags mismatched manifests when the hand bump's tier differs from
  the release's. A forgotten hand bump passes `prerelease` and is caught only on
  the next commit, which forces a sync commit after the tag.

### Additional context

- The consumer ships two surfaces of one plugin: `.claude-plugin/plugin.json`
  (Claude Code) and `vibe-plugin/plugin.json` (a Mistral Vibe port with no
  marketplace). Only the Claude surface gets the GitHub release and the
  marketplace entry; the extra manifest only needs its version moved and tagged.
- The consumer's current design and its gaps:
  `~/code/handoff/docs/design/release-infrastructure.md`, section "The Vibe
  surface and the coupled version". Its check is
  `~/code/handoff/scripts/check-versions.sh`.
- Once a dist tag ships this, the consumer runs
  `just update-plugin-dev dist-vX.Y.Z`, declares `vibe-plugin/plugin.json`,
  reduces `check-versions` to equality and rewrites that design section. That is
  the consumer's work, not part of this brief.
