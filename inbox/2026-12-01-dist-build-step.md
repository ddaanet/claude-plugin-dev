# Request: a build step in the dist build

From the handoff plugin (`autodrive-handoff`), 2026-12-01. A request with a
sketch, not a design; the shape is this repo's call.

## The problem

handoff is getting native ports for Mistral Vibe, Codex and agy. None of those
hosts lets a skill reach a directory outside its own, so each skill ships its
own copy of the shared checkpoint modules: today `vibe-plugin/` has one
canonical copy in `vibe-plugin/scripts/` and three committed copies in
`vibe-plugin/skills/*/`, kept equal by a `just sync-vibe` recipe and a
byte-equality test. The Codex port would add a second tree and about 16 more
committed copies (the four `SKILL.md` and the modules again).

Committed generated copies are noise in every diff and review. The dist branch
is the natural home for them: it is already the shipped tree, and a marketplace
entry (Claude's, and a Codex `.agents/plugins/marketplace.json` `git-subdir`
entry) can point at it. But `dist.sh` copies the listed paths from the release
commit verbatim, with no step that can generate files, and refuses symlinks, so
the copies have to be in the release commit.

## What would solve it

A plugin-owned build step that `dist.sh` runs on the tree it assembles, before
the checks and the commit: for example a `dist.build` file at the root naming a
command (a `just` recipe) run in a checkout of the release commit, whose outputs
under the listed paths land on `dist` and nowhere else. Points the design would
have to settle:

- The build reads the release commit, not the worktree, like the allowlist does.
- `just resume-release` rebuilds the same dist commit, so the step must be
  deterministic; a non-reproducible output would need refusing.
- `just dogfood` runs the same step, so the session loads what `dist` holds.
- The checks that follow (`check-refs` on the tree,
  `claude plugin validate --strict`) see the built tree.

handoff waits on this before building its Codex port; the Vibe port's committed
copies would move to it in the same change.
