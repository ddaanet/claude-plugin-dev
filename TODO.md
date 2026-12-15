## Open decisions

- Does an `AGENTS.md` line addressed to Vibe ("If you are Mistral Vibe, run the
  runner") stay inert for Codex and agy, which also read `AGENTS.md`? Vibe loads
  no project file but `AGENTS.md` (checked in `vibe/core/system_prompt.py`), so
  no Vibe-only file exists; the plan's constraint forbids the line reaching a
  harness with native SessionStart. Unchecked for Codex and agy; check before
  fixing the wording.

## Remaining

- Write the runner's implementation plan from
  `docs/references/session-start-runner.md`. Open there: where the runner, its
  `.sessionstart.d/` entries and its version stamp sit in the consumer repo;
  what a host sandbox lets entries write, only if a consumer runs one. Trigger:
  my human partner asks for the plan.
- Release the dogfood hook fixes (`8e67fa7`, `4651faf`, `8b32bf4`, plus the plan
  and hub commits) through the full `edify:release` cascade: `dev` holds
  release-worthy commits not on `main`. Trigger: my human partner asks for the
  release.
